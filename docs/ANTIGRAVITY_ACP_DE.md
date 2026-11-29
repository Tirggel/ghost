# Ghost 👻 × Google Antigravity & Agent Client Protocol (ACP)

Dieses Handbuch beschreibt die Integration von Ghost in die Agentic-Entwicklungsplattform **Google Antigravity** sowie die Nutzung des **Agent Client Protocol (ACP)** für standardisierte Interaktionen mit Entwicklungsumgebungen (Antigravity IDE, Zed, VS Code).

---

## 1. Architektur & Überblick

Ghost agiert sowohl als autonomer Coding-Agent in Antigravity-kompatiblen Editoren als auch als Gateway-Orchestrator für Dart/Flutter- und KI-Workflows:

```
┌────────────────────────────────────────────────────────┐
│        Google Antigravity IDE / agy CLI / Zed          │
└───────────────────────────▲────────────────────────────┘
                            │
               JSON-RPC 2.0 (STDIO / WS)
                            │
┌───────────────────────────▼────────────────────────────┐
│                  Ghost ACP Adapter                     │
│  - Handshake (`initialize`)                            │
│  - Guarded Autopilot (`reviewMode` / `autoAccept`)    │
│  - Session & Streaming (`session/prompt`, deltas)     │
│  - Context Provider (`context/query` via RAG)          │
└───────────────────────────▲────────────────────────────┘
                            │
┌───────────────────────────▼────────────────────────────┐
│            Ghost Pure-Dart Engine (`lib/engine.dart`)  │
│  - TaskOrchestrator & Ontologie-Routing (`HAT_KOMPETENZ`)│
│  - Swarm, Boost, Teamwork, Browser & Automations       │
│  - ObjectBox Vektor-RAG, Ontologie & Multi-Provider-Vault│
│  - Tools: ApplyPatch, EditFile, Exec, Browser, Kanban  │
└────────────────────────────────────────────────────────┘
```

> [!NOTE]
> `bin/ghost_acp.dart` und `lib/engine/**` sind strikt von Flutter (`dart:ui`) entkoppelt und nutzen bedingte Imports über `lib/engine/infra/objectbox_flutter_libs_stub.dart`, sodass der Headless-ACP-Server direkt auf der reinen Dart-VM läuft.

---

## 2. Ghost ACP Server starten

Ghost stellt ein dediziertes Binary bereit: [`bin/ghost_acp.dart`](../bin/ghost_acp.dart).

### 2.1 Standard-Betrieb via STDIO (für `agy` & Zed)
Im STDIO-Modus werden alle Diagnose-Logs nach `stderr` umgeleitet, sodass `stdout` strikt der JSON-RPC 2.0 Spezifikation folgt:

```bash
dart bin/ghost_acp.dart --workspace /pfad/zum/projekt
# Oder direkt mit dem kompilierten Binary aus ghost-releases/:
./ghost_acp --workspace /pfad/zum/projekt
```

Optionen:
* `-w, --workspace`: Arbeitsverzeichnis (Standard: `.`)
* `-s, --state-dir`: State-Verzeichnis überschreiben (Standard: geteiltes `~/.ghost`)
* `--isolated`: Projektlokales `<workspace>/.ghost` statt des geteilten `~/.ghost` verwenden
* `-c, --config`: Pfad zur Config-JSON überschreiben (Standard: `<state-dir>/ghost.json`, Fallback auf `config.json`)
* `-g, --guardrails`: Autopilot-Modus (`reviewMode` [Standard] oder `autoAccept`)
* `--ws` / `-p, --port`: Als WebSocket-Server (Standardport `3001`) statt STDIO starten
* `--no-browser`: Headless-Puppeteer-`browser`-Tool deaktivieren
* `--no-automations`: `AutomationManager`-Scheduler und `manage_automations` deaktivieren
* `-h, --help`: Hilfe & Argumentübersicht

### 2.2 State-Verwaltung & Multi-Provider-API-Keys
* **Geteilter State (Standard):** Standardmäßig lädt `ghost_acp` `~/.ghost/ghost.json` (teilt Ontologie, Progressive-Disclosure-Skills, Custom-Agenten und Workspaces mit der Desktop-App) und öffnet einen persistenten AES-256-`HiveSecureStorage`-Tresor (`vault.hive`).
* **Isolierter Modus (`--isolated`):** Hält State, Sessions und ObjectBox-RAG/Ontologie strikt in `<workspace>/.ghost` — ideal für CI-Läufe oder den Parallelbetrieb neben einer laufenden Ghost Desktop App.
* **Multi-Provider Env-Fallback (`CliSecureStorage`):** Alle 22+ KI-Provider und lokalen Endpoints lösen Schlüssel automatisch über Umgebungsvariablen (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GOOGLE_API_KEY` / `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, `XAI_API_KEY` / `GROK_API_KEY`, `MISTRAL_API_KEY`, `GROQ_API_KEY`, `MOONSHOT_API_KEY` / `KIMI_API_KEY`, `HUGGINGFACE_API_KEY` / `HF_TOKEN`, `OLLAMA_BASE_URL` / `OLLAMA_HOST`, `LMSTUDIO_BASE_URL` usw.) sowie `FLUTTERGHOST_*`-Präfixe auf.

### 2.3 Betrieb via WebSocket (Port 3001)
Für Multi-Client-Setups oder Remote-Container kann Ghost als WebSocket-Server gestartet werden:

```bash
dart bin/ghost_acp.dart --ws --port 3001 --workspace /pfad/zum/projekt
```

Zusätzlich stellt das integrierte Ghost-Gateway den Endpunkt unter `ws://127.0.0.1:3000/acp` bereit und brückt `acp.*`-Methoden auch über `/`.

---

## 3. Anbindung an Google Antigravity (`agy`)

In Antigravity-Projekten kann Ghost als benutzerdefinierter Subagent oder ACP-Agent konfiguriert werden.

### Konfiguration in `.antigravity/config.json` oder `settings.json`:
```json
{
  "acp": {
    "agents": {
      "ghost": {
        "command": "dart",
        "args": [
          "/pfad/zu/ghost/bin/ghost_acp.dart",
          "--workspace",
          "${workspaceFolder}",
          "--guardrails",
          "reviewMode"
        ],
        "capabilities": {
          "tools": true,
          "contextProviders": true,
          "editReview": true,
          "terminal": true
        }
      }
    }
  }
}
```

Ausführen eines Tasks mit dem Antigravity CLI:
```bash
agy run --agent ghost "Implementiere eine Authentifizierungs-Middleware in lib/auth.dart"
```

---

## 4. Guarded Autopilot & Sicherheitsstufen

Ghost implementiert analog zum Guarded Autopilot von Antigravity feingranulare Sicherheits-Gatings:

1. **`reviewMode` (Standard):**
   * Änderungen an Dateien (`apply_patch`, `edit_file`) oder die Ausführung von Shell-Befehlen lösen eine `session/review_request`-Benachrichtigung an den Client aus.
   * Der Client/Editor visualisiert den Diff und pausiert die Ausführung, bis der Benutzer bestätigt (`session/review_response` mit `decision: "accept"` oder `"reject"`).
2. **`autoAccept`:**
   * Autonome Ausführung für CI/CD-Pipelines oder vertrauenswürdige Refactorings.

Der Modus kann dynamisch über `session/set_autopilot_mode` umgeschaltet werden:
```json
{
  "jsonrpc": "2.0",
  "method": "session/set_autopilot_mode",
  "params": {
    "sessionId": "session-123",
    "mode": "autoAccept"
  },
  "id": 10
}
```

---

## 5. Workspace-RAG Context Provider & Slash-Modi

Ghost registriert sein ObjectBox-Vektor-RAG samt Knowledge Graph über [`acp_context_provider.dart`](../lib/engine/acp/acp_context_provider.dart) als Antigravity Context-Provider:

* **Provider-ID:** `ghost.workspace_rag`
* **Funktion:** Projektisolierte semantische Suche pro `workspacePath`, Knowledge-Graph-Fakten und strukturierte Workspace-Übersicht als Fallback.
* **Per-Turn Workspace-Scoping:** Jede ACP-Session besitzt ihr eigenes `workspaceRoot`, das ohne Mutation des globalen Agent-States via `workspaceDirOverride` übergeben wird (`session/set_workspace` & `workspace/list` inklusive).
* **Volle Slash-Mode- & Ontologie-Parität:** `session/prompt` unterstützt `/goal`, `/plan`, `/fix`, `/review`, `/think`, `/grill-me`, `/boost`, `/swarm`, `/teamwork` und `/browser` inklusive `HAT_KOMPETENZ`-Spezialisten-Routing und Kanban-Task-Lifecycle.

---

## 6. Antigravity Tools & Kanban-Bridge

Ghost exportiert spezialisierte Tools über [`antigravity_tools.dart`](../lib/services/antigravity/antigravity_tools.dart):

* `ghost_apply_patch`: Atomares Anwenden von SEARCH/REPLACE-Blöcken (`apply_patch`).
* `ghost_workspace_rag`: Abfragen des semantischen ObjectBox-Projektindex.
* `ghost_kanban_pipeline`: Zerlegung eines Antigravity-Plans in verknüpfte Ghost-Kanban-Tasks (`backlog` → `inProgress` → `done`).
* `ghost_vault_keys`: Sichere Auflistung gespeicherter Schlüsselnamen im Tresor ohne Offenlegung von Secrets.
* `ghost_exec`: Shell-Befehlsausführung mit automatischer Python-`.venv`- und `node_modules/.bin`-Umgebungsinjektion.
* `ghost_web_search`: DuckDuckGo Web-Recherche in Echtzeit.
