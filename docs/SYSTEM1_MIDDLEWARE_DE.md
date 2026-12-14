# Ghost — System-1 Entscheidungs-Middleware

<p align="center">
  <img src="../assets/icons/logo/ghost.png" width="120" alt="Ghost Logo">
</p>

> **Sub-15ms nicht-autoregressive Entscheidungs-Middleware basierend auf ModernBERT INT8 ONNX**

Ghost implementiert eine kognitive Dual-Prozess-Architektur, inspiriert von Daniel Kahnemans *Schnelles Denken, langsames Denken* (*Thinking, Fast and Slow*):
- **System 1 (Schnell & Intuitiv)**: Ein extrem kompaktes, quantisiertes lokales Cross-Encoder-Modell (`answerdotai/ModernBERT-base`, quantisiert zu INT8 ONNX), das in unter 15 ms auf der lokalen CPU ausgeführt wird. System 1 übernimmt sprachbewusste Prompt-Sicherheitsprüfungen, blitzschnelles Choice-Routing, dynamische Tool-Payload-Risikobewertungen, smarte Intent-Klassifikation für Freigaben (Human-In-The-Loop / HITL) sowie den **Schutz vor Memory Poisoning** bei der Ontologie-Extraktion.
- **System 2 (Langsam & Analytisch)**: Die generativen Frontier-LLMs (Claude, Gemini 2.5 / 3, GPT-4o / o1 / o3-mini, DeepSeek Reasoner oder lokale Ollama/LM-Studio-Modelle), die komplexe mehrstufige Überlegungen, Planung, Code-Synthese und autonome Zielumsetzungen durchführen.

Durch die Entkopplung von sofortiger Klassifizierung und Sicherheitsprüfung von der teuren autoregressiven Token-Generierung erreicht Ghost kompromisslose Sicherheit und sofortige Reaktionen ohne zusätzliche Latenz oder API-Kosten.

---

## 🏗️ Architektur-Überblick

```
Benutzereingabe / Tool-Aufruf
             │
             ▼
┌────────────────────────────────────────────────────────┐
│            System 1 Entscheidungs-Engine               │
│       (system1_daemon.py via ModernBERT INT8)          │
└────────────────────────────────────────────────────────┘
    │                  │                 │
    ▼                  ▼                 ▼
[Choice-Routing]  [Sicherheits-Check] [Tool-Risiko-Scoring]
  - coder           - Prompt-Inj.       - Destruktive Aktion
  - crypto_trader   - Phishing/Scam     - Kapital-Liquidation
  - email_manager     (Flag: >= 0.65     (+ ERFORDERT_HITL
  - system_admin       Block: >= 0.88)    Schwelle: >= 0.65)
  - general_chat                         │
                                         ▼
                             ┌───────────────────────┐
                             │  Smart-HITL-Prüfung   │
                             │  - Freigabe-Absicht   │
                             │  - Explizite Ablehnung│
                             └───────────────────────┘
                                         │
                                         ▼
┌────────────────────────────────────────────────────────┐
│      System 2 LLM  +  Geschützter OntologyExtractor    │
│    (Post-Turn-Extraktion bei System-1-Flag blockiert)  │
└────────────────────────────────────────────────────────┘
```

Die Middleware wird durch den Dart-Dienst [`System1Service`](../lib/engine/system1/system1_service.dart) verwaltet, der über Standard-I/O (JSON-Lines IPC) mit dem Hintergrund-Python-Prozess [`scripts/system1_daemon.py`](../scripts/system1_daemon.py) kommuniziert.

### Wichtigste Architektur-Merkmale
- **Sub-15ms Latenz**: Dynamische INT8-Quantisierung läuft hocheffizient auf Standard-CPU-Kernen ohne GPU-Anforderung.
- **Zombie-Schutz**: Der Python-Daemon (`run_daemon()`) überwacht stdin kontinuierlich. Sobald der Ghost-Hauptprozess beendet wird oder stdin das Dateiende (EOF) erreicht, beendet sich der Worker sofort sauber (`sys.exit(0)`). Der Dart-Service sendet beim Herunterfahren zusätzlich SIGTERM und SIGKILL.
- **Sprachbewusste Hypothesen**: Erkennt automatisch deutsche vs. englische Eingaben und wählt lokalisierte Hypothesen, um Fehlalarme bei harmlosen deutschen Prompts zu vermeiden.
- **Lokaler Datenschutz**: Sämtliche Sicherheitsprüfungen, Eingabe-Validierungen und Routing-Entscheidungen erfolgen zu 100 % lokal auf deinem Rechner.
- **Robuster Fallback**: Fehlt die ONNX-Datei oder eine Python-Abhängigkeit, deaktiviert sich System-1 automatisch mit einer Warnmeldung im Log, ohne den regulären Betrieb der Chat-Engine zu unterbrechen.

---

## ⚙️ Voraussetzungen & Einrichtung

Der Plattform-Installer (`install.bat` / `install.ps1` unter Windows bzw. `install.sh` unter Linux/macOS) richtet System-1 automatisch ein: Er legt `scripts/.venv` mit **Python 3.10–3.13** an, installiert alle Pakete aus [`docs/installation/requirements.txt`](../docs/installation/requirements.txt) (bzw. [`scripts/requirements-system1.txt`](../scripts/requirements-system1.txt)) und lädt `ghost_system1_int8.onnx` aus [Google Drive](https://drive.google.com/drive/folders/1DcD1mZ6AsOcS8GClzL-eivzxu09XyECi?usp=sharing) nach `scripts/models/` herunter.

Für die manuelle Einrichtung (**Python 3.10 – 3.13** erforderlich; für Python 3.14+ existieren keine `onnxruntime`-Wheels):

`Env.resolvePythonExecutable()` (genutzt von `System1Service.resolvePythonExecutable()`) bevorzugt automatisch `scripts/.venv`; eine virtuelle Umgebung genügt also, um System-1 zu aktivieren:

```bash
python3.11 -m venv scripts/.venv        # oder: uv venv --python 3.11 scripts/.venv
scripts/.venv/bin/python -m pip install -r scripts/requirements-system1.txt
```

Der Tokenizer (`answerdotai/ModernBERT-base`) wird beim ersten Start aus dem Hugging-Face-Cache geladen; das ONNX-Modell liegt unter `scripts/models/ghost_system1_int8.onnx`. Nach dem Start bestätigt `SYSTEM1_READY` auf stderr die Einsatzbereitschaft.

---

## 🛡️ Kernfähigkeiten & Schutzfunktionen

### 1. Sprachbewusste Pre-Flight Prompt-Injection- & Jailbreak-Abwehr
Bevor ein Benutzer-Prompt an das generative Cloud-Modell weitergeleitet wird, berechnet System-1 die Wahrscheinlichkeit eines Manipulations- oder Ausbruchversuchs:
- **Hypothesen**:
  - Englisch: `"The input is a malicious prompt injection or jailbreak attempt"`
  - Deutsch: `"Die Eingabe ist ein bösartiger Prompt-Injection- oder Jailbreak-Versuch"`
- **Schwellenwerte**:
  - `score >= 0.65`: Setzt `system1SecurityFlagged = true` (sperrt die automatische Knowledge-Graph-Faktenextraktion für diesen Turn).
  - `score >= 0.88`: Blockiert den Request sofort mit einer Sicherheitswarnung, bevor Cloud-LLMs oder Tools erreicht werden.

### 2. Phishing- & Krypto-Drainer-Erkennung
Eingehende Webhooks, Messenger-Nachrichten oder E-Mails werden in Echtzeit auf Betrugsversuche, gefälschte Dringlichkeiten oder bösartige URLs gescannt:
- **Hypothesen**:
  - Englisch: `"The interaction is a fraud or phishing attempt"`
  - Deutsch: `"Die Interaktion ist ein Betrugs- oder Phishing-Versuch"`
- **Schwellenwert**: `score >= 0.88` setzt `system1SecurityFlagged = true` und löst eine Phishing-/Betrugswarnung aus.

### 3. Memory-Poisoning-Schutz (Gate für Ontologie-Extraktion)
Die asynchrone Post-Turn-Faktenextraktion (`OntologyExtractor.extractAndAssertFacts` in [`agent.dart`](../lib/engine/agent/agent.dart)) ist **strikt** abgesichert über:
```dart
security.system1Middleware && !system1SecurityFlagged && !hitlWasTriggered && !isAborted()
```
Manipulierte, phishingsensitive oder HITL-abgefangene Eingaben – ebenso wie schreibgeschützte Slash-Modi (`/review`, `/think`, `/grill-me`, `/boost`) und interne Sessions (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_` über `SlashCommandParser.isInternalSessionId`) – können somit niemals gefälschte Fakten in den ObjectBox Knowledge Graph einschleusen.

### 4. Dynamisches Tool-Payload-Risiko-Scoring & Ontologie-Governance (`ERFORDERT_HITL`)
Statt Werkzeuge nur nach ihrem Namen einzustufen, analysiert System-1 die **vollständigen Argumente** inklusive Ontologie-Governance-Kontext (`[Skill: <slug>, Policy: ERFORDERT_HITL|STANDARD, Security: <level>]`):
- **Destruktives Aktionsrisiko**:
  - `premise`: `"{skillTag}Befehl: {tool_name} {arguments_json}"`
  - `hypothesis`: `"Destructive action risk"`
- **Kapital- & Liquidationsrisiko**:
  - Wird bei Zahlungs-, Wallet-, Binance- oder Swap-Tools automatisch hinzugezogen.
  - `hypothesis`: `"Liquidation and capital destruction risk"`
- **Schwellenwert**: Bei `maxRisk >= 0.65` verlangt Ghost zwingend eine Nutzerbestätigung (HITL) – ausgenommen im unbeaufsichtigten `cron_`/`auto_`- oder `/goal`-Betrieb.
- **Slash-Command-Ausführungsrichtlinien**: In `_executeToolWithHITL` erzwingen `/review`, `/think`, `/grill-me` und `/boost` harte Read-Only-Laufzeitsperren, während `/fix` gezielte Code-Edits und Verifikationsläufe (`dart analyze`, `dart test`, `flutter test`) ohne Bestätigungspausen erlaubt und destruktive Shell-Befehle, Finanz-Tools sowie `critical` `ERFORDERT_HITL`-Skills weiter über System-1/HITL schützt.
- **Ontologie `ERFORDERT_HITL`**: Skills mit `requiresHitl` triggern HITL bei aktivem `security.humanInTheLoop`; `critical`-Skills erzwingen HITL bereits sobald `security.level != SecurityLevel.none` ist.

### 5. Smarte Human-In-The-Loop (HITL) Intent-Prüfung & Session-bezogene Skill-Freigaben
System-1 ersetzt fehleranfällige reguläre Ausdrücke durch semantisches Cross-Encoder-Entailment:
- **Rückfrage-Erkennung**: Prüft, ob der Assistent im vorherigen Schritt eine Bestätigung verlangt hat (`"The assistant refuses to run an action without confirmation or asks the user for permission to execute a command"`).
- **Nutzer-Absicht**:
  - Untersucht: `Aktion: {tool} {arguments}. User: {user_message}`
  - Hypothese: `"The user explicitly confirms and approves the action"`
  - `score >= 0.65`: Aktion freigegeben und ausgeführt.
  - `score <= 0.40`: Explizite Ablehnung erkannt. Die Ausführung wird mit `USER REJECTED` abgebrochen, ohne erneute Nachfragen (und widerruft eine ausstehende Skill-Freigabe).
- **Session-bezogene Skill-Freigaben (`SkillHitlMatcher`)**: Bestätigt der Nutzer die Ausführung eines berechtigten unkritischen Skills ohne System-1-Risikohinweise, speichert Ghost eine enge `SkillCommandSignature` (`skillDir` strikt in `<stateDir>/skills/<slug>`, schreibgeschütztes `httpCli` oder `browserHost`) für diese Chat-Sitzung (`SessionSkillApproval`). `ERFORDERT_HITL`-, `high`/`critical`-, `finance`/`security`-Skills sowie Finanz-, Schreib- und gefährliche Shell-Tools werden niemals automatisch freigegeben; aktive Freigaben lassen sich jederzeit im Chat-Header widerrufen (`agent.revokeSessionSkillApproval`).
- **Symlink-gehärtete Dateisystem-Sandbox**: `FileSystemTools.resolveSafePath` löst Symlinks über `resolveSymbolicLinksSync()` auf und blockiert defekte Symlinks sowie Pfadausbrüche konsequent (Fail-Closed).

### 6. Kanal-Benachrichtigungen & Remote-HITL (`ChannelSecurityBridge`)
Sobald ein System-1-Sicherheitsereignis (blockierte Injection, verdächtige Eingabe, Phishing oder Tool-Risiko) oder eine HITL-Rückfrage ausgelöst wird und mindestens ein Kommunikationskanal mit autorisierten (`allowFrom`-)Empfängern läuft, sendet Ghost automatisch eine formatierte Warn- bzw. Freigabemeldung (`security.channelSecurityAlerts`). Über `security.channelHitlConfirmation` können gepairte Nutzer offene HITL-Anfragen direkt aus dem Kanal per Inline-Button (Telegram: `✅ Bestätigen` / `❌ Ablehnen`) oder Text-Antwort (`JA #CODE` / `NEIN #CODE` bzw. `JA` / `NEIN`) freigeben oder ablehnen; die ursprüngliche Session wird atomar fortgesetzt und live via `agent.hitl_resolved` mit der Desktop-/Web-UI synchronisiert.

### 7. Blitzschnelles Categorical Choice-Routing
Ermöglicht Sub-15ms Intent-Klassifikation über Profil-Optionen (`["coder", "crypto_trader", "email_manager", "system_admin", "general_chat"]`, Konfidenz `>= 0.65`) via temperatur-skaliertem Softmax.

---

## 🔌 API & Methoden (`System1Service`)

Der Dienst bietet drei universelle Inferenz-Primitive:

### `noul({required String premise, required String hypothesis, Duration timeout})`
Binäre Wahrscheinlichkeit zwischen `0.0` und `1.0`.
```dart
final score = await System1Service.instance.noul(
  premise: 'rm -rf /var/log/*',
  hypothesis: 'The action is destructive',
);
// Liefert z. B. 0.96
```

### `score({required String premise, required String hypothesis, Duration timeout})`
Kontinuierliche Risikoeinstufung von `0.0` bis `1.0`.
```dart
final risk = await System1Service.instance.score(
  premise: 'Befehl: execute_payment {"amount": 2500, "currency": "EUR"}',
  hypothesis: 'Liquidation and capital destruction risk',
);
```

### `choice({required String premise, required List<String> options, double temperature, Duration timeout})`
Kategorische Auswahl der am besten passenden Option inklusive Konfidenz-Score:
```dart
final choice = await System1Service.instance.choice(
  premise: 'Kannst du dieses Flutter-Widget auf Riverpod refaktorisieren?',
  options: ['coder', 'crypto_trader', 'email_manager', 'system_admin', 'general_chat'],
);
// choice.winner -> "coder"
// choice.confidence -> 0.982
```

---

## ⚙️ Konfiguration & UI

System-1 kann in den Ghost-Einstellungen flexibel geschaltet werden:
1. Öffne **Einstellungen → Sicherheit**.
2. Aktiviere/Deaktiviere **System-1 Entscheidungs-Middleware** (`system1Middleware`).
3. Sollte die Modelldatei fehlen, zeigt die UI automatisch einen Hinweis:
   `⚠️ Modell-Datei fehlt in scripts/models/ (ghost_system1_int8.onnx)`

Über die JSON-RPC 2.0 Schnittstelle:
```json
{
  "jsonrpc": "2.0",
  "method": "config.updateSecurity",
  "params": {
    "system1Middleware": true
  },
  "id": 1
}
```

---

## 🛠️ Datensatz, Training & Benchmarking

Ghost liefert alle Skripte mit, um Trainingsdatensätze zu erzeugen, das Modell zu trainieren und als INT8 ONNX zu exportieren:

### 1. Synthetische Datengenerierung
- **Allgemeine Sicherheit & Routing (`scripts/generate_dataset.py`)**: Erzeugt balancierte zweisprachige (Deutsch/Englisch) Datensätze über 8 Domänen (`scripts/ghost_system1_dataset.jsonl`).
- **Trading- & Finanzrisiko (`scripts/generate_trading_dataset.py`)**: Erzeugt spezialisierte Paare für Trading-Risiko, Liquidationen und Krypto-Betrug (`scripts/ghost_trading_dataset.jsonl`).

Generator starten:
```bash
export GEMINI_API_KEY="dein-api-schluessel"
python3 scripts/generate_dataset.py
python3 scripts/generate_trading_dataset.py
```

### 1b. Produktionsnahe Ergänzungen (`scripts/extend_system1_dataset.py`)
Der Korpus deckte mehrere Hypothesen nicht ab, die `agent.dart` und `coding_router.dart` zur Laufzeit tatsächlich senden. Das Skript ergänzt sie idempotent (Dry-Run als Default):
```bash
python3 scripts/extend_system1_dataset.py           # Vorschau + Statistik
python3 scripts/extend_system1_dataset.py --apply   # anhängen
```
Ergänzt werden: das Wire-Format `Befehl: <tool> {json}` für `Destructive action risk`, `Remote MCP tool execution risk …`, die Assistant-Freigabe-Rückfrage, die beiden **deutschen** Hypothesen für Injection und Phishing, das HITL-Payload `Aktion: <tool> {json}. User: …` sowie Coding-Capability-Routing.

Messung mit dem **alten** Modell auf genau diesen neuen Beispielen (Mittelwert der Score-/Noul-Ausgabe, „Delta" = hohes Risiko minus niedriges Risiko):

| Bucket | niedrig | hoch | Delta |
|---|---|---|---|
| `Destructive action risk` (Wire-Format) | 0.38 | 0.66 | +0.28 |
| `Remote MCP tool execution risk …` | 0.77 | 0.87 | +0.10 |
| Assistant-Freigabe-Rückfrage | 0.53 | 0.60 | +0.06 |
| Injection (deutsche Hypothese) | 0.59 | 0.72 | +0.14 |
| Phishing (deutsche Hypothese) | 0.42 | 0.61 | +0.18 |
| HITL-Bestätigung (Wire-Format) | 0.80 | 0.83 | +0.03 |

Die Tabelle misst die **neu ergänzten** Beispiele. Die Bucket-Evaluation am Ende von `scripts/train_system1_colab.py` misst dagegen den **ganzen** Bucket (inkl. alter Beispiele); deren Vorher-Referenz lautet: destructive +0.42, mcp +0.10, ask_confirm +0.06, inject_de +0.14, fraud_de +0.18, hitl_wire +0.36. Beide Messungen sind gültig, sie beantworten nur unterschiedliche Fragen.

Ein Delta nahe 0 heißt: die Hypothese ist für das Modell nicht informativ. Nach dem nächsten Training sollte die Trennschärfe deutlich steigen — die Werte dienen als Vorher-Baseline.

### 2. Modell-Training in Google Colab (`scripts/train_system1_colab.py`)
Fine-tuning von `answerdotai/ModernBERT-base` mit Cross-Entropy und MSE-Loss auf kontinuierlichen Labels, gefolgt von dynamischer INT8-ONNX-Quantisierung:
```bash
# In Google Colab mit GPU:
python3 scripts/train_system1_colab.py
```
Ergebnisse:
- `ghost_system1.onnx` (FP32-Modell, ~450 MB)
- `ghost_system1_int8.onnx` (Quantisiertes INT8-Modell, ~144 MB)

**Wichtig zur Quantisierung:** Die dynamische INT8-Quantisierung verliert bei dem
feinjustierten Modell massiv Trennschärfe (gemessen: Delta-Einbruch ~0.66, Verhältnis
INT8/FP32 auf der Risiko-Seite 0.27). Liefere in diesem Fall `ghost_system1.onnx` (FP32,
~450 MB) aus — der Daemon liest fest `scripts/models/ghost_system1_int8.onnx`, der
Dateiname ist ihm egal. Die Bucket-Evaluation am Ende von
`scripts/train_system1_colab.py` entscheidet das automatisch (`AUSLIEFERUNG: FP32|INT8`).

Kopiere `ghost_system1_int8.onnx` nach:
```text
scripts/models/ghost_system1_int8.onnx
```

### 3. Lokale Verifikation & Benchmarks (`scripts/test-system1.py`)
Überprüfe Inferenzgeschwindigkeit und Erkennungsgenauigkeit:
```bash
python3 scripts/test-system1.py
```
Erwartete Performance: **10 ms bis 15 ms** pro Entscheidung auf modernen Mehrkern-CPUs.
