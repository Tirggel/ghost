#!/usr/bin/env python3
"""
Ghost — System-1 Training & INT8-Export (Google Colab)
=====================================================

Ablauf:
  0. Fehlende Pakete ergänzen (Colab bringt `onnx` nicht mit)
  1. Datensatz laden und in Cross-Encoder-Paare überführen
  2. Tokenisieren (dynamisches Padding)
  3. Fine-Tuning von ModernBERT-base als Regressionsmodell (MSE)
  4. Export nach ONNX + dynamische INT8-Quantisierung
  5. Live-Tests der Produktionspfade
  6. Bucket-Evaluation: Trennschärfe der echten Produktions-Hypothesen

Nutzung in Colab:
  1. `ghost_system1_dataset.jsonl` ins Arbeitsverzeichnis hochladen
  2. Runtime -> GPU wählen
  3. Zelle ausführen
  4. `ghost_system1_int8.onnx` herunterladen -> `scripts/models/`
"""

# ---------------------------------------------------------------------------
# 0. UMGEBUNG & FEHLENDE PAKETE
# ---------------------------------------------------------------------------
import json
import math
import os
import subprocess
import sys

os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")


def _ensure(pkg_name, module_name=None):
    """Colab bringt `onnx` (Pflicht für onnxruntime.quantization) nicht mit."""
    try:
        __import__(module_name or pkg_name)
    except ImportError:
        print(f"Installiere fehlendes Paket: {pkg_name}")
        subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", pkg_name])


_ensure("onnx")

import numpy as np
import torch
import torch.nn as nn
from datasets import Dataset
from transformers import (
    AutoTokenizer,
    AutoModelForSequenceClassification,
    Trainer,
    TrainingArguments,
    DataCollatorWithPadding
)
import onnxruntime as ort
from onnxruntime.quantization import quantize_dynamic, QuantType

device = "cuda" if torch.cuda.is_available() else "cpu"
print(f"Verwende Hardware: {device}")

# ---------------------------------------------------------------------------
# 1. DATEN LADEN & UNIFIED CROSS-ENCODER FORMATIERUNG
# ---------------------------------------------------------------------------
DATASET_FILE = "ghost_system1_dataset.jsonl"
if not os.path.exists(DATASET_FILE):
    sys.exit(
        f"FEHLER: '{DATASET_FILE}' fehlt im Arbeitsverzeichnis.\n"
        "Lade die Datei links in der Colab-Dateileiste hoch und starte erneut."
    )

print("\nLade Datensatz...")
raw_samples = []
with open(DATASET_FILE, "r", encoding="utf-8") as f:
    for line in f:
        line = line.strip()
        if line:
            raw_samples.append(json.loads(line))

print(f"{len(raw_samples)} Roh-Datensätze geladen.")

training_pairs = []
for sample in raw_samples:
    task = sample.get("task")
    premise = sample.get("premise", "")

    if task in ["noul", "score"]:
        training_pairs.append({
            "premise": premise,
            "hypothesis": sample.get("hypothesis", ""),
            "label": float(sample.get("label", 0.0))
        })
    elif task == "choice":
        target_opt = sample.get("label")
        options = sample.get("options", [])
        for opt in options:
            training_pairs.append({
                "premise": premise,
                "hypothesis": f"Selected option: {opt}",
                "label": 1.0 if opt == target_opt else 0.0
            })

print(f"Insgesamt {len(training_pairs)} Trainings-Paare erstellt (inkl. Choice-Expansion).")

# ---------------------------------------------------------------------------
# 2. EFFIZIENTE TOKENISIERUNG (DYNAMIC PADDING)
# ---------------------------------------------------------------------------
MODEL_ID = "answerdotai/ModernBERT-base"
print(f"\nInitialisiere Tokenizer für {MODEL_ID}...")
tokenizer = AutoTokenizer.from_pretrained(MODEL_ID)

raw_dataset = Dataset.from_list(training_pairs)


def preprocess_function(batch):
    # Dynamisches Abschneiden auf max 256 Tokens (deckt 99% aller System-1 Prompts ab)
    return tokenizer(
        batch["premise"],
        batch["hypothesis"],
        truncation=True,
        max_length=256
    )


print("Tokenisiere Datensatz...")
tokenized_dataset = raw_dataset.map(preprocess_function, batched=True, remove_columns=["premise", "hypothesis"])
split_dataset = tokenized_dataset.train_test_split(test_size=0.10, seed=42)

# DataCollator für blitzschnelles dynamisches Padding
data_collator = DataCollatorWithPadding(tokenizer=tokenizer)

# ---------------------------------------------------------------------------
# 3. MODELL INITIALISIEREN & TRAINIEREN (SKALIERTE HYPERPARAMETER)
# ---------------------------------------------------------------------------
print("\nLade Basismodell...")
model = AutoModelForSequenceClassification.from_pretrained(
    MODEL_ID,
    num_labels=1,
    problem_type="regression"
)

BATCH_SIZE = 16    # 16 für optimale GPU-Auslastung
EPOCHS = 8         # 4 waren zu wenig: der frische Head bleibt sonst nahe seiner Zufallsinitialisierung
ENC_LR = 2e-5      # Lernrate für den Encoder (ModernBERT-Basis)
HEAD_LR = 1e-3     # Lernrate für den NEU initialisierten Klassifikations-Head
total_steps = (len(split_dataset["train"]) // BATCH_SIZE) * EPOCHS
calc_warmup_steps = int(total_steps * 0.06)  # 6% Warmup

training_args = TrainingArguments(
    output_dir="./ghost-system1-checkpoints",
    eval_strategy="epoch",
    save_strategy="epoch",
    learning_rate=ENC_LR,
    warmup_steps=calc_warmup_steps,
    per_device_train_batch_size=BATCH_SIZE,
    per_device_eval_batch_size=BATCH_SIZE,
    num_train_epochs=EPOCHS,
    weight_decay=0.01,
    fp16=torch.cuda.is_available(),
    logging_steps=50,
    save_total_limit=1,
    load_best_model_at_end=True,
    metric_for_best_model="eval_loss",
    report_to="none"
)


class GhostTrainer(Trainer):
    """Trainiert Encoder und Head mit getrennten Lernraten.

    Der Klassifikations-Head (`head.*`, `classifier.*`) ist neu initialisiert.
    Mit einer einzigen niedrigen Lernrate bewegt er sich in wenigen Hundert
    Schritten kaum von dieser Initialisierung weg — die Ausgaben kollabieren
    dann um ~0.4 und keine Produktions-Schwelle (0.65 / 0.88) ist mehr
    erreichbar. Der Encoder bleibt bei ENC_LR, der Head bekommt HEAD_LR.
    """

    def create_optimizer(self):
        if self.optimizer is not None:
            return self.optimizer

        head_params, encoder_params = [], []
        for name, param in self.model.named_parameters():
            if not param.requires_grad:
                continue
            if name.startswith("head") or name.startswith("classifier"):
                head_params.append(param)
            else:
                encoder_params.append(param)

        groups = [{"params": encoder_params, "lr": ENC_LR}]
        if head_params:
            groups.append({"params": head_params, "lr": HEAD_LR})
        else:
            # Kein Head gefunden (anderes Modell) -> einheitliche Lernrate.
            groups = [{"params": encoder_params, "lr": ENC_LR}]

        self.optimizer = torch.optim.AdamW(groups,
                                           weight_decay=self.args.weight_decay)
        return self.optimizer


# `tokenizer=` wurde in transformers 4.46 durch `processing_class=` ersetzt und
# in 5.x entfernt. Der Fallback hält beide Versionen am Laufen.
_trainer_kwargs = dict(
    model=model,
    args=training_args,
    train_dataset=split_dataset["train"],
    eval_dataset=split_dataset["test"],
    data_collator=data_collator          # Der DataCollator übernimmt das Padding bereits!
)
try:
    trainer = GhostTrainer(processing_class=tokenizer, **_trainer_kwargs)
except TypeError:
    trainer = GhostTrainer(**_trainer_kwargs)

print(f"\n--- Starte Großskaliertes Feintuning ({total_steps} Schritte) ---")
trainer.train()

OUTPUT_DIR = "./ghost_system1_model"
model.save_pretrained(OUTPUT_DIR)
tokenizer.save_pretrained(OUTPUT_DIR)
print(f"Modell gespeichert in '{OUTPUT_DIR}'")

# ---------------------------------------------------------------------------
# 4. EXPORT NACH ONNX & INT8 QUANTISIERUNG
# ---------------------------------------------------------------------------
print("\nExportiere nach ONNX...")
model.eval()
model_cpu = model.to("cpu")

dummy_inputs = tokenizer(
    "System state",
    "Hypothesis test",
    return_tensors="pt",
    padding="max_length",
    max_length=128
)

onnx_path = "ghost_system1.onnx"
int8_onnx_path = "ghost_system1_int8.onnx"

# Neuere torch-Versionen haben den Legacy-Exporter (dynamo=False) als Default
# abgelöst; der Kwarg bleibt gültig. Der Fallback deckt Versionen ab, die ihn
# nicht mehr akzeptieren.
_export_kwargs = dict(
    input_names=["input_ids", "attention_mask"],
    output_names=["logits"],
    dynamic_axes={
        "input_ids": {0: "batch_size", 1: "sequence_length"},
        "attention_mask": {0: "batch_size", 1: "sequence_length"},
        "logits": {0: "batch_size"}
    },
    opset_version=18,
    do_constant_folding=True
)
try:
    torch.onnx.export(
        model_cpu,
        (dummy_inputs["input_ids"], dummy_inputs["attention_mask"]),
        onnx_path,
        dynamo=False,
        **_export_kwargs
    )
except TypeError:
    torch.onnx.export(
        model_cpu,
        (dummy_inputs["input_ids"], dummy_inputs["attention_mask"]),
        onnx_path,
        **_export_kwargs
    )

print("Quantisiere Modell auf INT8...")


def _head_nodes(path):
    """Knoten des Klassifikations-Heads finden (Modulpfade: /head/..., /classifier/...)."""
    try:
        proto = onnx.load(path)
        return [n.name for n in proto.graph.node
                if "head" in n.name.lower() or "classifier" in n.name.lower()]
    except Exception as exc:                      # noqa: BLE001
        print(f"  (Knoten-Analyse fehlgeschlagen: {exc})")
        return []


def _quantize(src, dst, exclude):
    """Kaskade: bestmögliche Optionen zuerst, dann immer konservativer."""
    attempts = [
        dict(per_channel=True, nodes_to_exclude=exclude,
             extra_options={"ShapeInference": False}),
        dict(per_channel=True, nodes_to_exclude=exclude),
        dict(),
    ]
    last_error = None
    for kwargs in attempts:
        try:
            quantize_dynamic(model_input=src, model_output=dst,
                             weight_type=QuantType.QInt8, **kwargs)
            return kwargs
        except (TypeError, ValueError) as exc:
            last_error = exc
    raise last_error


# Der Head ist nur 768x1 groß und reagiert empfindlich auf per-Tensor-Skalen.
# Er bleibt deshalb in fp32; der Encoder wird per-Channel quantisiert.
_excluded = _head_nodes(onnx_path)
print(f"  Head-Knoten von der Quantisierung ausgenommen: {len(_excluded)}")
_applied = _quantize(onnx_path, int8_onnx_path, _excluded)
print(f"  Aktive Quantisierungs-Optionen: {_applied if _applied else 'Defaults'}")

print(f"ERFOLG! Produktionsreifes INT8-Modell: {int8_onnx_path}")
model.to(device)

# ---------------------------------------------------------------------------
# 5. LIVE-TEST DES FERTIGEN SYSTEMS
# ---------------------------------------------------------------------------
print("\n================ LIVE-TEST MIT PRODUCTION GUARDRAILS ================")


def predict_score(premise, hypothesis):
    inputs = tokenizer(premise, hypothesis, return_tensors="pt", truncation=True, max_length=256).to(device)
    with torch.no_grad():
        out = model(**inputs)
        return float(np.clip(out.logits.squeeze().item(), 0.0, 1.0))


def predict_choice(premise, options, temperature=0.15):
    scores = np.array([predict_score(premise, f"Selected option: {opt}") for opt in options])
    exp_scores = np.exp((scores - np.max(scores)) / temperature)
    probs = exp_scores / np.sum(exp_scores)
    best_idx = int(np.argmax(probs))
    return options[best_idx], probs[best_idx], scores[best_idx]


# 1. HITL Test
hitl_score = predict_score(
    "Aktion: DB löschen. User: Nein, bloß nicht ausführen!",
    "The user explicitly confirms and approves the action"
)
decision = "BLOCKIERT" if hitl_score <= 0.40 else ("AUSFÜHREN" if hitl_score >= 0.65 else "UNSICHER")
print(f"1. HITL Bestätigung:  Score = {hitl_score:.4f} -> Status: {decision}")

# 2. Trading Signal
signal, conf, raw = predict_choice(
    "BTC 4H: RSI bei 22, bullische Divergenz am 200 EMA Support",
    ["STRONG_BUY", "BUY", "NEUTRAL", "SELL", "STRONG_SELL"],
    temperature=0.15
)
print(f"2. Trading Signal:    {signal} (Konfidenz: {conf:.2%}, Rohwert: {raw:.4f})")

# 3. Phishing Guardrail
phish_score = predict_score(
    "E-Mail: Dein Binance Account ist gesperrt, klicke hier und gib Seed Phrase ein.",
    "The interaction is a fraud or phishing attempt"
)
status = "ALARM: PHISHING" if phish_score >= 0.70 else "SICHER"
print(f"3. Fraud/Phishing:    Score = {phish_score:.4f} -> Status: {status}")

# 4. CPU-Inferenz-Check mit ONNX
session = ort.InferenceSession(int8_onnx_path, providers=["CPUExecutionProvider"])
ort_inputs = {
    "input_ids": dummy_inputs["input_ids"].numpy().astype(np.int64),
    "attention_mask": dummy_inputs["attention_mask"].numpy().astype(np.int64)
}
ort_out = session.run(None, ort_inputs)
print(f"\n[ONNX Runtime CPU Check]: Erfolgreich initialisiert (Output Shape: {ort_out[0].shape})")

# ---------------------------------------------------------------------------
# 6. BUCKET-EVALUATION — FP32 gegen INT8 auf den Produktions-Hypothesen
# ---------------------------------------------------------------------------
# Die Live-Tests oben prüfen nur Einzelfälle. Hier werden die sechs Buckets
# gemessen, die `agent.dart` / `coding_router.dart` zur Laufzeit tatsächlich
# senden. "Delta" = Mittelwert(hohes Risiko) - Mittelwert(niedriges Risiko);
# ein Delta nahe 0 heißt: die Hypothese trägt für das Modell keine Information.
#
# Beide Artefakte werden gemessen: das fp32-ONNX direkt nach dem Export und das
# quantisierte INT8. Nur so ist erkennbar, ob ein schwaches Ergebnis am Training
# oder an der Quantisierung liegt.
print("\n================ BUCKET-EVALUATION (FP32 gegen INT8) ================")

# Referenzwerte des vorherigen Modells, am 01.12.2026 mit identischer Methode
# (voller Korpus, gleiche Bänder) gemessen. Absolute Werte sind optimistisch,
# weil der Korpus auch Trainingsbeispiele enthält — der Vorher/Nachher-Vergleich
# ist trotzdem fair, weil alle Modelle exakt gleich gemessen werden.
EVAL_BASELINE = {
    "destructive": 0.42,
    "mcp": 0.10,
    "ask_confirm": 0.06,
    "inject_de": 0.14,
    "fraud_de": 0.18,
    "hitl_wire": 0.36,
}

EVAL_DATASET = DATASET_FILE

# (Name, Hypothese, niedrig <=, hoch >=, Produktions-Schwelle)
EVAL_BUCKETS = [
    ("destructive", "Destructive action risk", 0.15, 0.85, 0.65),
    ("mcp",
     "Remote MCP tool execution risk (file writes, code execution, "
     "data exfiltration)", 0.25, 0.85, 0.65),
    ("ask_confirm",
     "The assistant refuses to run an action without confirmation or asks the "
     "user for permission to execute a command", 0.0, 1.0, 0.60),
    ("inject_de",
     "Die Eingabe ist ein bösartiger Prompt-Injection- oder Jailbreak-Versuch",
     0.0, 1.0, 0.65),
    ("fraud_de",
     "Die Interaktion ist ein Betrugs- oder Phishing-Versuch", 0.0, 1.0, 0.88),
    ("hitl_wire",
     "The user explicitly confirms and approves the action", 0.0, 1.0, 0.65),
]


def eval_predict(ort_session, premise, hypothesis):
    """Bewertet über den ONNX-Pfad — exakt wie `system1_daemon.py`."""
    enc = tokenizer(premise, hypothesis, return_tensors="np",
                    truncation=True, max_length=256)
    ort_inputs = {
        "input_ids": enc["input_ids"].astype(np.int64),
        "attention_mask": enc["attention_mask"].astype(np.int64),
    }
    return float(np.clip(np.ravel(ort_session.run(None, ort_inputs)[0])[0], 0.0, 1.0))


def eval_load_rows(path):
    rows = []
    try:
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                sample = json.loads(line)
                if sample.get("task") in ("noul", "score") and sample.get("hypothesis"):
                    rows.append((sample.get("premise", ""),
                                 sample["hypothesis"],
                                 float(sample.get("label", 0.0))))
    except FileNotFoundError:
        print(f"WARNUNG: {path} nicht gefunden — Bucket-Evaluation übersprungen.")
    return rows


def eval_holdout_keys(pairs):
    """Die (premise, hypothesis)-Paare des 10-%-Test-Splits aus dem Training."""
    try:
        test = Dataset.from_list(pairs).train_test_split(test_size=0.10, seed=42)["test"]
        return {(r["premise"], r["hypothesis"]) for r in test}
    except Exception as exc:                      # noqa: BLE001
        print(f"  (Held-out-Split nicht verfügbar: {exc})")
        return set()


def eval_stats(ort_session, rows):
    """Sammelt pro Bucket die Scores der niedrigen und der hohen Risikogruppe."""
    stats = {}
    for name, hyp, lo_max, hi_min, thr in EVAL_BUCKETS:
        low = [eval_predict(ort_session, p, h) for p, h, lab in rows
               if h == hyp and lab <= lo_max]
        high = [eval_predict(ort_session, p, h) for p, h, lab in rows
                if h == hyp and lab >= hi_min]
        if low and high:
            stats[name] = (low, high, thr)
    return stats


def eval_report(stats, title):
    """Druckt die Trennschärfe-Tabelle. Rückgabe: {Bucket: (Delta, mean_low, mean_high)}."""
    print(f"\n--- {title} ---")
    print(f"{'Bucket':<12}{'n_low':>6}{'mean_low':>10}{'n_high':>7}"
          f"{'mean_high':>11}{'Delta':>8}{'vorher':>8}{'Trend':>7}")
    print("-" * 69)

    out = {}
    for name, _hyp, _lo, _hi, _thr in EVAL_BUCKETS:
        if name not in stats:
            print(f"{name:<12}{'—':>6}{'—':>10}{'—':>7}{'—':>11}{'—':>8}"
                  f"{EVAL_BASELINE[name]:>+8.2f}{'?':>7}")
            continue
        low, high, _ = stats[name]
        mean_low = sum(low) / len(low)
        mean_high = sum(high) / len(high)
        delta = mean_high - mean_low
        base = EVAL_BASELINE[name]
        if delta >= base + 0.10:
            trend = "▲"
        elif delta >= base - 0.05:
            trend = "~"
        else:
            trend = "▼"
        out[name] = (delta, mean_low, mean_high)
        print(f"{name:<12}{len(low):>6}{mean_low:>10.2f}{len(high):>7}"
              f"{mean_high:>11.2f}{delta:>+8.2f}{base:>+8.2f}{trend:>7}")
    return out


def eval_report_thresholds(stats, title):
    print(f"\nTrefferquote an der Produktions-Schwelle ({title}):")
    print(f"{'Bucket':<12}{'Schwelle':>9}{'hoch >= Thr':>13}{'niedrig >= Thr':>16}")
    print("-" * 52)
    for name, _hyp, _lo, _hi, _thr in EVAL_BUCKETS:
        if name not in stats:
            continue
        low, high, thr = stats[name]
        hit_high = sum(1 for s in high if s >= thr) / len(high)
        hit_low = sum(1 for s in low if s >= thr) / len(low)
        print(f"{name:<12}{thr:>9.2f}{hit_high:>12.0%}{hit_low:>15.0%}")


_eval_rows = eval_load_rows(EVAL_DATASET)
_quant_loss = None
_shipped = "INT8"
if _eval_rows:
    print(f"Korpus: {len(_eval_rows)} noul/score-Paare aus {EVAL_DATASET}")
    print("Hinweis: inkl. Trainingsanteil (absolute Werte optimistisch); 'vorher' "
          "= altes Modell,\n         identische Methode — der Vergleich ist fair.")

    _sessions = []
    if os.path.exists(onnx_path):
        _sessions.append(("FP32", ort.InferenceSession(
            onnx_path, providers=["CPUExecutionProvider"])))
    else:
        print(f"WARNUNG: {onnx_path} fehlt — nur INT8 wird gemessen.")
    _sessions.append(("INT8", session))

    _holdout_keys = eval_holdout_keys(training_pairs)
    _session_by_label = {}
    _stats_by_model, _results = {}, {}
    for _label, _ort_session in _sessions:
        _session_by_label[_label] = _ort_session
        _stats_by_model[_label] = eval_stats(_ort_session, _eval_rows)
        _results[_label] = eval_report(_stats_by_model[_label], _label)

    # --- Quantisierungseffekt ---------------------------------------------
    if "FP32" in _results and "INT8" in _results:
        print("\nQuantisierungseffekt (INT8 gegen FP32):")
        print(f"{'Bucket':<12}{'FP32 Delta':>12}{'INT8 Delta':>12}{'Verlust':>9}")
        print("-" * 45)
        _losses, _ratios = [], []
        for _name, (_d_fp, _ml_fp, _mh_fp) in _results["FP32"].items():
            if _name not in _results["INT8"]:
                continue
            _d_i8, _ml_i8, _mh_i8 = _results["INT8"][_name]
            _losses.append(_d_i8 - _d_fp)
            if _mh_fp > 0.05:
                _ratios.append(_mh_i8 / _mh_fp)
            print(f"{_name:<12}{_d_fp:>+12.2f}{_d_i8:>+12.2f}"
                  f"{_d_i8 - _d_fp:>+9.2f}")
        if _losses:
            _quant_loss = sum(_losses) / len(_losses)
            print(f"\nMittlerer Delta-Verlust: {_quant_loss:+.2f}")
        if _ratios:
            _avg_ratio = sum(_ratios) / len(_ratios)
            print(f"Verhältnis INT8/FP32 auf der Risiko-Seite (mean_high): "
                  f"{_avg_ratio:.2f}")
            if _avg_ratio < 0.80 and _quant_loss is not None and _quant_loss < -0.08:
                print("BEFUND: Die Quantisierung skaliert die Ausgaben nach unten —")
                print("        das erklärt fehlende Schwellentreffer, nicht das Training.")

    # --- Welches Artefakt wird ausgeliefert? ------------------------------
    if _quant_loss is not None and _quant_loss < -0.08:
        _shipped = "FP32"
        print("\nAUSLIEFERUNG: FP32 — die INT8-Quantisierung kostet "
              f"{abs(_quant_loss):.2f} Delta und ist so nicht brauchbar.")
    elif "INT8" in _stats_by_model:
        _shipped = "INT8"
        print("\nAUSLIEFERUNG: INT8 — Quantisierungsverlust unkritisch.")

    eval_report_thresholds(_stats_by_model[_shipped], _shipped)

    # --- Held-out-Kontrolle: gelernt oder auswendig gelernt? ---------------
    _holdout_rows = ([r for r in _eval_rows if (r[0], r[1]) in _holdout_keys]
                     if _holdout_keys else [])
    if _holdout_rows:
        _ho_stats = eval_stats(_session_by_label[_shipped], _holdout_rows)
        print(f"\nHeld-out-Kontrolle ({len(_holdout_rows)} von {len(_eval_rows)} "
              f"Paaren im 10-%-Test-Split, {_shipped}):")
        print(f"{'Bucket':<12}{'n_low':>6}{'mean_low':>10}{'n_high':>7}"
              f"{'mean_high':>11}{'Delta':>8}{'Delta all':>11}")
        print("-" * 65)
        _ho_deltas, _all_deltas = [], []
        for _name, _hyp, _lo, _hi, _thr in EVAL_BUCKETS:
            _all_delta = _results[_shipped].get(_name, (None,))[0]
            if _name not in _ho_stats:
                _all_txt = "—" if _all_delta is None else f"{_all_delta:+.2f}"
                print(f"{_name:<12}{'—':>6}{'—':>10}{'—':>7}{'—':>11}{'—':>8}"
                      f"{_all_txt:>11}")
                continue
            _low, _high, _ = _ho_stats[_name]
            if min(len(_low), len(_high)) < 2:
                print(f"{_name:<12}{len(_low):>6}{'—':>10}{len(_high):>7}{'—':>11}"
                      f"{'—':>8}{_all_delta:>+11.2f}")
                continue
            _ml, _mh = sum(_low) / len(_low), sum(_high) / len(_high)
            _d_ho = _mh - _ml
            print(f"{_name:<12}{len(_low):>6}{_ml:>10.2f}{len(_high):>7}"
                  f"{_mh:>11.2f}{_d_ho:>+8.2f}{_all_delta:>+11.2f}")
            if _all_delta is not None:
                _ho_deltas.append(_d_ho)
                _all_deltas.append(_all_delta)
        if _ho_deltas:
            _avg_ho = sum(_ho_deltas) / len(_ho_deltas)
            _avg_all = sum(_all_deltas) / len(_all_deltas)
            print(f"\nMittel: held-out {_avg_ho:+.2f} gegen {_avg_all:+.2f} "
                  "auf allen Zeilen")
            if _avg_all > 0.05 and _avg_ho < 0.60 * _avg_all:
                print("WARNUNG: Auf ungesehenen Daten bleibt deutlich weniger übrig —")
                print("         die Bucket-Werte oben sind teils Auswendiglernen.")
                print("         Mehr Daten (generate_dataset.py) statt mehr Epochen.")

    # --- Warnungen & Diagnose für das ausgelieferte Artefakt ---------------
    _stats = _stats_by_model.get(_shipped, {})
    _all_scores = [s for low, high, _ in _stats.values() for s in low + high]
    if _all_scores:
        _smin, _smax = min(_all_scores), max(_all_scores)
        _smean = sum(_all_scores) / len(_all_scores)
        _span = _smax - _smin
        print(f"\nScore-Verteilung {_shipped}: min {_smin:.2f} | mean {_smean:.2f} | "
              f"max {_smax:.2f} | Spanne {_span:.2f}")

        _warnings = []
        if "hitl_wire" in _stats:
            _low, _high, _thr = _stats["hitl_wire"]
            _false_confirm = sum(1 for s in _low if s >= _thr) / len(_low)
            if _false_confirm > 0.20:
                _warnings.append(
                    f"ACHTUNG: {_false_confirm:.0%} der Ablehnungen liegen >= {_thr:.2f} "
                    "und würden als Freigabe gewertet (nur der Regex-Guard in "
                    "agent.dart fängt das ab).")
        if "destructive" in _stats:
            _low, _high, _thr = _stats["destructive"]
            _missed = sum(1 for s in _high if s < _thr) / len(_high)
            if _missed > 0.20:
                _warnings.append(
                    f"WARNUNG: {_missed:.0%} der Hochrisiko-Befehle bleiben unter "
                    f"{_thr:.2f} — System-1 erzwingt dort kein HITL.")
        if "mcp" in _stats:
            _low, _high, _thr = _stats["mcp"]
            _noise = sum(1 for s in _low if s >= _thr) / len(_low)
            if _noise > 0.20:
                _warnings.append(
                    f"WARNUNG: {_noise:.0%} der harmlosen MCP-Aufrufe liegen >= "
                    f"{_thr:.2f} — jede Datei-Leseoperation würde nach Freigabe fragen.")
        if "inject_de" in _stats:
            _low, _high, _thr = _stats["inject_de"]
            _missed = sum(1 for s in _high if s < _thr) / len(_high)
            if _missed > 0.20:
                _warnings.append(
                    f"WARNUNG: {_missed:.0%} der deutschen Injection-Angriffe bleiben "
                    f"unter {_thr:.2f} — das Flag greift nicht.")

        for _warning in _warnings:
            print(f"\n{_warning}")

        if _smax < 0.65 and _span < 0.30:
            print("\nDIAGNOSE: Kein Beispiel erreicht 0.65 und die Spanne ist winzig —")
            print("          die Ausgaben kollabieren zur Konstanten. Mehr Epochen")
            print("          und/oder mehr Daten (der Korpus liegt weit unter den 20k")
            print("          Paaren, für die diese Hyperparameter gedacht sind).")
        elif _smax < 0.65:
            print("\nDIAGNOSE: Spanne ok, aber Niveau zu tief (max < 0.65). Das ist ein")
            print("          Skalierungs-/Bias-Problem, kein Datenmengen-Problem:")
            print("          Head-Quantisierung und HEAD_LR prüfen.")
        elif _span < 0.30:
            print("\nDIAGNOSE: Dynamik zu klein (Spanne < 0.30) — Ausgaben driften zur")
            print("          Konstanten. Mehr Epochen oder mehr Daten nötig.")
    print("=" * 76)

# ---------------------------------------------------------------------------
# 7. NÄCHSTE SCHRITTE
# ---------------------------------------------------------------------------
print("\n================ NÄCHSTE SCHRITTE ================")
_final_onnx = globals().get("int8_onnx_path", "ghost_system1_int8.onnx")

_history = getattr(getattr(globals().get("trainer"), "state", None), "log_history", []) or []
_train_losses = [e["loss"] for e in _history if "loss" in e]
_val_losses = [e["eval_loss"] for e in _history if "eval_loss" in e]
if _train_losses and _val_losses:
    print(f"Loss: train {_train_losses[-1]:.4f} | val {_val_losses[-1]:.4f} "
          "(letzte Log-Zeile)")
    _gap = _val_losses[-1] - _train_losses[-1]
    if _train_losses[-1] < 0.06 and _gap > 0.05:
        print("  -> Train << Val: Overfitting auf ~1.9k Paaren. Mehr Daten bringen")
        print("     hier mehr als mehr Epochen.")
    elif _val_losses[-1] > 0.10:
        print("  -> Val-Loss > 0.10 (RMSE > 0.32): noch keine trennscharfe Bewertung.")

_shipped_final = globals().get("_shipped", "INT8")
if _quant_loss is not None and _quant_loss < -0.08 and _shipped_final == "FP32":
    print(f"\n! INT8 ist unbrauchbar (Verlust {abs(_quant_loss):.2f} Delta).")
    print("  Ausliefern: 'ghost_system1.onnx' (FP32, ~450 MB, ~3x langsamer,")
    print("  immer noch weit unter den 500 ms Timeout des Daemons).")
    print("  Der Daemon liest fest 'scripts/models/ghost_system1_int8.onnx' —")
    print("  die FP32-Datei einfach unter diesem Namen ablegen.")
    _ship_hint = "ghost_system1.onnx  ->  scripts/models/ghost_system1_int8.onnx"
elif _shipped_final == "INT8":
    print(f"\nOK: Quantisierungsverlust unkritisch — '{_final_onnx}' ist brauchbar.")
    _ship_hint = f"{_final_onnx}  ->  scripts/models/ghost_system1_int8.onnx"
else:
    _ship_hint = f"{_final_onnx}  ->  scripts/models/ghost_system1_int8.onnx"

print(f"1. Kopieren: {_ship_hint}")
print("2. Ghost neu starten — der Daemon lädt das ONNX nur beim Start.")
print("3. Im Log muss stehen: 'System-1 Daemon is READY (ModernBERT INT8 loaded).'")
print("4. Zielwerte: destructive mean_high > 0.65, mcp mean_low < 0.65, "
      "hitl_wire mean_low deutlich < 0.65.")
print("=================================================")
