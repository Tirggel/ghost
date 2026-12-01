# 🧑‍💻 Coding-System — Lokale Modelle, Ontologie-Routing & MCP

Ghost kann zusätzlich zu den Online-Providern lokale Coding-Modelle und
Sprach-Tooling nutzen. Alles wird in der **Ontologie** konfiguriert und damit
zusammen mit `ontology_backup.json` exportiert und wiederhergestellt — es gibt
keine versteckte zweite Konfigurationsquelle.

> [!NOTE]
> Das Coding-System gehört zum **Alpha**-Funktionsumfang. Es ist standardmäßig
> aktiv, aber ein fehlender lokaler Server bremst keinen Turn: Lokale Endpunkte
> werden mit 500 ms Timeout geprüft, danach greift der Standard-Provider.

---

## 1. Voraussetzungen

Du brauchst mindestens einen lokalen Inferenz-Endpunkt. Die vorkonfigurierten
Defaults zielen auf [Ollama](https://ollama.com/); llama.cpp und jeder
OpenAI-kompatible Server funktionieren ebenfalls.

### Ollama (Standard)

```bash
ollama serve
ollama pull qwen2.5-coder:1.5b-base   # FIM-Completion, 8k Kontext
ollama pull qwen2.5-coder:3b          # Patches und Tests, 16k Kontext
```

### llama.cpp

Starte `llama-server` mit der OpenAI-kompatiblen API und lege den Endpunkt unter
**Einstellungen → Toolbox → Coding & MCP** an (oder bearbeite den vorhandenen
Endpunkt):

```bash
llama-server -m qwen2.5-coder-3b-instruct-q4_k_m.gguf \
  --host 127.0.0.1 --port 8080 --ctx-size 16384
```

- **Basis-URL:** `http://localhost:8080/v1`
- **Provider-Typ:** `llama_cpp`
- **FIM-Modus:** `infill` (nutzt `/infill`); Ollama nutzt `generate` über
  `/api/generate`

Die passende Provider-Karte und der API-Key-Eintrag stehen unter
**Einstellungen → API-Verwaltung**:

![llama.cpp-Provider in der API-Verwaltung](ui-preview/api_keys_llama_cpp.png)

### MCP-Sprachserver (optional)

Der Dart/Flutter-MCP-Server (`dart mcp-server`) ist aktiv vorkonfiguriert.
Python- und TypeScript-MCP-Server sind **deaktiviert** vorkonfiguriert, bis ein
gültiger Befehl und eine lauffähige Umgebung hinterlegt sind.

---

## 2. Coding-Engine konfigurieren

Öffne **Einstellungen → Toolbox → Coding & MCP**. Der Tab zeigt den
Master-Schalter, den Live-Status der Endpunkte, die lazy MCP-Server und die
Verifikationsgrenzen.

![Sitzungsmodell mit llama.cpp](ui-preview/session_model_llama_cpp.png)

Typische Ersteinrichtung:

1. **Lokale Coding-Engine aktivieren** eingeschaltet lassen.
2. Die zwei vorkonfigurierten Ollama-Endpunkte prüfen:
   - `Local FIM 1.5B` → `qwen2.5-coder:1.5b-base` (8k Kontext, GBNF, FIM)
   - `Local Coding Agent 3B` → `qwen2.5-coder:3b` (16k Kontext, native Tools)
3. **Jetzt prüfen** drücken; der Status-Chip wechselt auf **Online**, sobald der
   Server antwortet.
4. Optional im Sitzungsmodell-Dialog ein lokales Modell als Standard für einen
   bestimmten Agenten festlegen. Ohne Pin entscheidet **Auto (Ontologie)**
   weiterhin pro Aufgabe.

![Modell als Standard für einen Agenten übernehmen](ui-preview/session_model_agent_default.png)

> [!IMPORTANT]
> Ein fest gewähltes Modell im Sitzungsmodell-Dialog ist ein **expliziter Pin**
> und deaktiviert das Coding-Routing für diese Sitzung. **Auto (Ontologie)**
> entfernt den Pin und überlässt Provider, Modell und Tools dem Router.

---

## 3. Ontologie-Modell

Die Infrastruktur wird als generische `OntologyNode`s und Kanten gespeichert —
für das Coding-System werden keine neuen ObjectBox-Entity-Klassen generiert.

| Entity-Typ | Kanonischer Key | Zweck |
|---|---|---|
| `CodingAgent` | `codingagent:inline\|local\|architect` | Inferenz-Routing-Ziel |
| `InferenzEndpunkt` | `endpoint:fim_1_5b\|coding_3b\|fallback_online` | Provider, Modell, Kontext und Schema-Modus |
| `CodingFaehigkeit` | `capability:inline_fim\|single_file_patch\|unit_test_gen\|multi_file_architecture` | Fähigkeits-Knoten |
| `McpServer` | `mcpserver:dart\|python\|typescript` | Lazy stdio/HTTP-MCP-Server |
| `McpFaehigkeit` | `mcp:dart_sdk`, … | Tools eines Servers |
| `ProgrammingLanguage` | `language:dart`, … | Sprachen, die ein Server unterstützt |

| Prädikat | Domain → Range | Bedeutung |
|---|---|---|
| `NUTZT_ENDPUNKT` | `CodingAgent` → `InferenzEndpunkt` | Routing-Kandidat |
| `HAT_KOMPETENZ` | `CodingAgent` → `CodingFaehigkeit` | Was der Agent kann |
| `UNTERSTUETZT_SPRACHE` | `McpServer` → `ProgrammingLanguage` | Sprachfilter für MCP |
| `BIETET_FAEHIGKEIT` | `McpServer` → `McpFaehigkeit` | Vom Server bereitgestellte Tools |
| `NUTZT_MCP` | `CodingAgent` → `McpServer` | Diesen Server an den Agenten binden |

Alle Coding-Entity-Typen und -Prädikate sind **Governance-geschützt**: Die
Fakten-Extraktion aus Gesprächen kann sie weder anlegen noch umbenennen oder neu
verdrahten. Nur der Seeder und die Coding-Einstellungen/-RPCs schreiben
Infrastruktur-Knoten. Backups enthalten trotzdem alles, und
`CodingOntologySeeder` repariert fehlende Knoten nach einem Restore.

---

## 4. Routing („Auto (Ontologie)“)

`CodingRouter` kombiniert drei Signale:

1. **Workspace-Spracherkennung** — Dateiendungen und Manifeste, wobei `.git`,
   `build`, `node_modules`, `.venv` und `.dart_tool` ignoriert werden.
2. **System-1-Intent-Prüfung** — ein schneller lokaler Cross-Encoder wählt eine
   der vier Fähigkeiten (Schwelle `0.55`), mit Heuristik-Fallback.
3. **Ontologie-Kanten** — welcher `CodingAgent` diese Fähigkeit bedienen kann,
   welcher Endpunkt online ist und welcher MCP-Server zu den erkannten Sprachen
   passt.

Routing-Regeln:

- Lokale Endpunkte werden mit **500 ms Connect-Timeout** und 30-s-Cache geprüft.
- `multi_file_architecture` eskaliert auf `codingagent:architect`, wenn keine
  lokale 3B-Fähigkeit erreichbar ist.
- Kein passender Endpunkt → der Standard-Provider wird genutzt, exakt wie vor
  dem Coding-System.
- Kurze Bestätigungen (`ja`, `ok`, `mach weiter`, …) behalten die aktive
  Coding-Route, die in den Metadaten der Assistenten-Nachricht gespeichert ist.
- Lokale Coding-Turns beschränken die Tools auf `read_file`, `apply_patch`,
  `edit_file`, `list_dir` und die aktiven `mcp__*`-Tools. `bash`/`terminal`
  fehlen bewusst, damit kleine Modelle Dateien patchen statt `sed -i`
  auszuprobieren.

Der Router loggt eine Zeile pro Turn:
`Coding route: capability=… agent=… endpoint=… model=… tier=… mode=… escalated=…`.

---

## 5. MCP-Server

MCP-Server (`entityType: McpServer`) unterstützen **stdio** und **Streamable
HTTP**.

- Start lazy beim ersten Tool-/Lookup-Aufruf; Stopp nach
  `idleTimeoutSeconds` (Default `120`).
- Höchstens `maxConcurrentMcpServers` (Default `3`) laufen gleichzeitig.
- Nach einem Fehler folgt ein 5-minütiger Cooldown.
- Server sehen ausschließlich den aktiven Workspace als MCP-`roots`
  (`file://<workspace>`).
- stdio-Server erhalten nur die in `envKeys` deklarierten Vault-Keys plus
  `PATH`, `HOME` und `TMP`.
- Nur Server für die erkannten Sprachen werden angebunden; maximal 24
  `mcp__<server>__<tool>`-Tools pro Turn.
- Jeder MCP-`tools/call` läuft durch die normale Read-only-Policy,
  HITL-Bestätigung und System-1-Risikobewertung.

---

## 6. Tools und Patch-Verifikation

| Tool | Zweck | Read-only |
|---|---|---|
| `ghost_coding_route` | Vorschau auf Agent, Endpunkt, MCP-Server und Sprachen | ja |
| `ghost_lookup_docs` | Doku/Signaturen on demand über den Sprach-MCP (max. 2500 Zeichen) | ja |
| `mcp_call` | Expliziter, allowlisteter MCP-Tool-Aufruf | nein |
| `apply_patch` | Kompakte atomare `SEARCH/REPLACE`-Blöcke mit Verifikation | nein |

`apply_patch` und `edit_file` verifizieren die geschriebene Datei über den
Sprach-MCP (Analyzer/Linter) oder einen lokalen Fallback (`dart analyze`,
`python3 -m py_compile`, `tsc --noEmit`, `cargo check`). Nach
`coding.maxVerifyAttempts` (Default `2`) fehlgeschlagenen Verifikationen werden
weitere Patches an dieser Datei verweigert (`VERIFY LOOP LIMIT`), damit kleine
Modelle nicht endlos schleifen.

Weitere Schutzmechanismen:

- `ToolCallBatch` dedupliziert identische Tool-Aufrufe pro Modellantwort.
- Lokale Coding-Routen erlauben genau **einen Tool-Aufruf pro Schritt**.
- `RepeatedToolCallGuard` stoppt, wenn derselbe Aufruf in zwei aufeinanderfolgenden
  Iterationen erneut kommt.
- `ToolFailureLoopGuard` stoppt nach zwei identischen Tool-Fehlern.
- `HitlLoopGuard` stoppt nach zwei aufeinanderfolgenden HITL-blockierten
  Iterationen.

---

## 7. Konfiguration

`GhostConfig.coding` (`CodingConfig`) liegt in `~/.ghost/ghost.json` und wird in
`lib/engine/config/schema.dart` validiert.

| Schlüssel | Default | Bereich / Hinweise |
|---|---|---|
| `enabled` | `true` | Master-Schalter; `false` stellt das Verhalten vor dem Coding-System wieder her |
| `autoRoute` | `true` | Coding-Agent/Endpunkt pro Turn aus der Ontologie auflösen |
| `verifyAfterEdit` | `true` | Analyzer/Linter nach Patches ausführen |
| `mcpEnabled` | `true` | Lazy MCP-Server erlauben |
| `mcpIdleTimeoutSeconds` | `120` | `10–3600` |
| `maxConcurrentMcpServers` | `3` | `1–10` |
| `maxVerifyAttempts` | `2` | `0–5` |

```json
{
  "coding": {
    "enabled": true,
    "autoRoute": true,
    "verifyAfterEdit": true,
    "mcpEnabled": true,
    "mcpIdleTimeoutSeconds": 120,
    "maxConcurrentMcpServers": 3,
    "maxVerifyAttempts": 2
  }
}
```

Das gesamte Subsystem deaktivierst du über **Einstellungen → Toolbox → Coding &
MCP → Lokale Coding-Engine aktivieren** (oder `coding.enabled: false`). Ghost
verhält sich dann exakt wie ein Build ohne Coding-System.

---

## 8. RPC-Kurzreferenz

Alle Methoden sind in der **[RPC-API-Referenz](RPC_API_REFERENCE_DE.md)**
dokumentiert:

- `config.updateCoding`
- `coding.status`
- `coding.endpoints.list` / `.probe` / `.update`
- `coding.mcp.list` / `.setEnabled` / `.stop`
- Event `coding.changed`

---

## 9. Fehlerbehebung

| Symptom | Prüfen |
|---|---|
| Endpunkt bleibt **Offline** | Läuft der Server? Ist `baseUrl` von derselben Maschine erreichbar? Ollama nutzt standardmäßig `http://localhost:11434`. |
| Router nutzt immer den Online-Provider | Ist ein Sitzungsmodell gepinnt? Sind `coding.enabled` / `autoRoute` aktiv? Hat ein Endpunkt die passende Fähigkeit? |
| `apply_patch` verweigert Bearbeitung | `maxVerifyAttempts` erreicht; Analyzer-Fehler beheben und erneut versuchen oder Limit erhöhen. |
| MCP-Tools fehlen | Server deaktiviert, Sprach-Mismatch, Idle-Timeout erreicht oder `mcpEnabled=false`. |
| llama.cpp meldet `exceeds the available context size` | Prompt/Verlauf kürzen oder `ctx` erhöhen; das gilt als terminaler Kontext-Overflow. |

---

## Verwandte Dokumentation

- **[Ontologie & Knowledge Graph](ONTOLOGY_DE.md)** — T-Box/A-Box-Modell, Backups und Graph-Explorer.
- **[System-1 Decision Middleware](SYSTEM1_MIDDLEWARE_DE.md)** — Intent- und Risikobewertung für den Router.
- **[Google Antigravity & ACP](ANTIGRAVITY_ACP_DE.md)** — Headless-Coding-Agent und Guarded Autopilot.
- **[RPC-API-Referenz](RPC_API_REFERENCE_DE.md)** — Request/Response-Payloads aller oben genannten Methoden.
