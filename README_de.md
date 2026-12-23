# Ghost

<p align="center">
  <img src="assets/icons/logo/ghost.png" width="150" alt="Ghost Logo">
</p>

> [!WARNING]
> **Beta-Version & Sicherheitshinweis**: Ghost befindet sich aktuell in der **Beta-Phase**. Die Kernfunktionen sind stabilisiert, die Software befindet sich jedoch weiterhin in aktiver Entwicklung und kann Fehler enthalten.
>
> *   **KI-Risiken**: KI-Modelle können "halluzinieren" (falsche Informationen als Fakten darstellen).
> *   **Sicherheit**: Prompt-Injection-Angriffe sind möglich, bei denen die KI durch manipulierte Eingaben zu unerwünschten Aktionen verleitet werden kann.
> *   **Konten & Daten**: Nutzen Sie Ghost ausschließlich mit **Test-Accounts** für verbundene Dienste (APIs, Google Workspace, etc.). Verwenden Sie niemals Ihre echten Primär- oder Produktions-Accounts.
> *   **Haftungsausschluss**: Die Nutzung erfolgt auf eigene Gefahr in einer **sicheren, isolierten Umgebung**. Es wird keine Haftung für Schäden, Datenverlust oder unerwartete Aktionen der KI übernommen.

**Version 0.6.1 (Beta)** &nbsp; &bull; &nbsp; <a href="https://aquawitchcode.dev/">Entwickler-Website</a> &nbsp; &bull; &nbsp; <a href="README.md">English</a>

**Ghost** ist ein schlanker, selbst-gehosteter persönlicher KI-Assistent, der mit den von Google entwickelten Technologien [Dart](https://github.com/dart-lang) und [Flutter](https://github.com/flutter) realisiert wurde.

### 🏗️ Architektur auf einen Blick

Ghost bietet eine moderne, integrierte Architektur:
- **Integrierte Engine**: Ein hochperformantes Backend, das KI-Agenten, Speicher und Werkzeuge verwaltet—direkt in die Anwendung integriert.
- **Multi-Workspace / Code-Projekte**: Lokale Projektordner hinzufügen oder neue anlegen (inkl. optionalem `git init`), Live-Git-Branches prüfen, Workspaces pro Chat ohne Beeinflussung paralleler Sessions wechseln, Workspace-RAG je Projekt isolieren und über eine Symlink-gehärtete Dateisystem-Sandbox absichern.
- **Coding-System (lokale CPU-Modelle & MCP)**: Ontologie-geroutete Inferenz-Endpunkte für Ollama, llama.cpp und OpenAI-kompatible Server, sprachbewusstes MCP-Tooling und verifizierte `SEARCH/REPLACE`-Patches für autonomes Coding auf lokaler Hardware.
- **Sleek UI**: Eine minimalistische, leistungsstarke Benutzeroberfläche für Desktop (Linux, macOS, Windows) und Web.
- **Agenten & Skills**: Erweiterbare KI-Fähigkeiten über ein modulares, Markdown-basiertes System mit **Opt-Out Progressive Skill Loading** (`disabledSkills` & On-Demand-Laden via `ghost_load_skill`).
- **Kanban, Swarm & Task-Orchestrierung**: Integriertes Multi-Agenten-Kanban-System für automatisiertes Aufgabenmanagement, Abhängigkeitsverfolgung (`dependsOnIds`), autonome `/goal`-, `/plan`-, `/fix`-, `/boost`- & `/teamwork`-Workflows, ein Live-**Swarm Board** (`/swarm`, `/swarm board`) sowie **ontologiegestütztes Multi-Agent-Routing & Delegation** (`HAT_KOMPETENZ`, `ghost_delegate_task`).
- **Automations & Geplante Workflows**: Eigener Automations-Arbeitsbereich mit lesbaren Zeitplänen, `+ Create with Prompt`-KI-Assistent, **`manage_automations`**-Agent-Tool, dynamischem `Auto (Ontologie)`-Agent-Routing, Provider-/Modell-Overrides und persistenter Run-Historie samt vollständigen Chat-Transkripten.
- **Design Systems**: Zentrale Theme-Verwaltung mit individuellem Branding, Markdown-basiertem Styling ("The Monolith") und einheitlicher Token-Verteilung.
- **Memory Engine**: Dreistufiges lokales Wissen mit Hive (Standard), ObjectBox (Workspace- & Langzeit-RAG) sowie einer **nativen ObjectBox-Ontologie & Knowledge-Graph-Memory** (T-Box/A-Box-Regeln, Multi-Hop-Inferenz, interaktiver Node-Graph-Explorer und Unsloth/HuggingFace JSONL SFT-Export/-Import).
- **System-1 Entscheidungs-Middleware**: Ultraschnelle, nicht-autoregressive lokale ModernBERT INT8 ONNX Engine für Sub-15ms Vorab-Sicherheitsprüfungen, Choice-Routing, Tool-Payload-Risikobewertung, smarte HITL-Freigabeprüfung und Memory-Poisoning-Schutz.
- **Google Antigravity & ACP**: Nativer Agent Client Protocol (ACP) Adapter über STDIO und WebSocket, der Ghost als autonomen Coding-Agenten mit Antigravity CLI (`agy`), der Antigravity IDE und Zed verbindet.

---

## 🚀 Installation & Setup

> 💡 **Tipp**: Wenn du Ghost einfach nur nutzen möchtest, lade dir das fertige Desktop-Release für **Linux**, **Windows** oder **macOS** direkt unter **[GitHub Releases](https://github.com/Tirggel/ghost/releases)** (oder lokal unter **[ghost-releases](./ghost-releases)**) herunter, entpacke das Archiv, führe das enthaltene **Install-Skript** aus und starte Ghost 😊

### ⚡ Ein-Klick-Setup (Fertiges Release)

Jedes Release-Archiv enthält ein passendes Install-Skript für dein System. Es richtet automatisch alle benötigten System-Runtimes (inkl. **Microsoft Visual C++ Redistributable x64 DLLs** unter Windows, GTK3/ALSA/libsecret unter Linux sowie Gatekeeper-Freigabe unter macOS), **ObjectBox (`6.0.0-rc`)**, **FFmpeg**, **Python 3.10–3.13** (`scripts/.venv` samt Requirements) ein und lädt das **System-1-ONNX-Modell** automatisch in `scripts/models/` herunter:

- **Windows:** Doppelklick auf `install.bat` (oder `powershell -ExecutionPolicy Bypass -File .\install.ps1 -Start`), danach `ghost.exe` starten.
- **Linux:** `chmod +x install.sh && ./install.sh --start` ausführen (oder danach `./ghost` starten).
- **macOS:** `chmod +x install.sh && ./install.sh --start` ausführen (oder danach `Ghost.app` öffnen).

Für Builds aus dem Quellcode oder manuelle Konfigurationen folge unserer ausführlichen Installationsanleitung:

👉 **[Installation & Setup Guide (English)](docs/installation/INSTALLATION_EN.md)**
👉 **[Installs- & Setup-Anleitung (Deutsch)](docs/installation/INSTALLATION_DE.md)**

### 🪄 Erststart: Einfache Einrichtung
Ghost ist so konzipiert, dass es direkt einsatzbereit ist. Beim ersten Start führt dich ein interaktiver **Einrichtungsassistent** durch die Konfiguration.

Wenn du das Projekt aus dem Quellcode baust, führe einfach Folgendes aus:
```bash
flutter run
```

> [!IMPORTANT]
> **Sicherheitseinstellungen nach der Erstinstallation überprüfen!**
> Nach einem Reset werden alle Sicherheitseinstellungen auf **Level "none" (alles deaktiviert)** zurückgesetzt.
> Öffne nach dem ersten Start die App und navigiere zu **Einstellungen → Sicherheit**, um die Einstellungen deinen Bedürfnissen anzupassen:
>
> | Einstellung | Beschreibung | Empfehlung |
> |---|---|---|
> | **Human-In-The-Loop (HITL)** | Fordert Bestätigung vor sensiblen Aktionen | ✅ Aktivieren |
> | **Prompt-Härtung** | Schützt vor Jailbreaks & Prompt-Injection | ✅ Aktivieren |
> | **System-1 Middleware** | Ultraschnelles ModernBERT-INT8-Modell für Pre-Flight-Sicherheit & smartes HITL | ✅ Aktivieren (sofern Modell vorhanden) |
> | **Netzwerk-Einschränkung** | Isoliert Web-Tools bei hohem Sicherheitsniveau | ⚠️ Nach Bedarf |
> | **Prompt-Analyzer** | Erweiterte Analyse eingehender Prompts | ⚠️ Nach Bedarf |
>
> Für normale Nutzung empfiehlt sich mindestens **Level "medium"** (HITL + Prompt-Härtung aktiv).

### 🪄 Setup-Assistent & Wiederherstellung
Für neue Benutzer bietet Ghost einen interaktiven **Einrichtungsassistenten**, der automatisch startet, wenn die Anwendung noch nicht konfiguriert ist.

> [!TIP]
> **System-Wiederherstellung**: Wenn du bereits ein Backup hast, kannst du dieses direkt im ersten Schritt des Assistenten hochladen. Ghost stellt dann automatisch alle Agenten, Einstellungen und sogar deine verschlüsselten API-Token wieder her.

### 🛠️ Wartung & Backup
Ghost verfügt über einen dedizierten **Zurücksetzen / Wartungs-Tab** (**Einstellungen → Zurücksetzen**), der dir volle Kontrolle über dein System gibt:
- **Factory Reset**: Vollständiges Zurücksetzen der Anwendung und Datenbanken mit explizitem Bestätigungsschutz (`CONFIRM_RESET`), geräuschlosem, hochperformantem Reset und automatischem Neustart.
- **System-Backup**: Erstellt ein selektives, verschlüsseltes ZIP-Archiv deiner Konfiguration (`config`, `vault`, `sessions`, `skills`, `design`, `automations`, `memory` sowie `ontology` als portables `ontology_backup.json` samt `backup_manifest.json`).
- **Wiederherstellung**: Prüft enthaltene Sektionen über `backup_manifest.json` und stellt wahlweise das Gesamtsystem oder gezielte Teilbereiche wieder her (inkl. Live-Hot-Restore für reine Ontologie-Backups ohne Neustart).
- **Design Systems**: Verwalte, exportiere und stelle visuelle Themes unabhängig wieder her.

### 📚 Weiterführende Dokumentation
- **[Ontologie & Knowledge-Graph-Anleitung](docs/ONTOLOGY_DE.md)**: T-Box/A-Box-Schema, 30 Standard-Prädikate, interaktiver Graph-Explorer, SFT-JSONL-Export/-Import und System-1 Memory-Poisoning-Schutz.
- **[Coding-System-Anleitung](docs/CODING_SYSTEM_DE.md)**: Lokale Coding-Modelle (Ollama, llama.cpp), Ontologie-Routing, `Auto (Ontologie)`, lazy MCP-Server, verifiziertes `apply_patch` und der Tab „Coding & MCP“.
- **[Automations & Geplante Workflows](docs/AUTOMATIONS_DE.md)**: Eigener Automations-Arbeitsbereich, `+ Create with Prompt`-Assistent, `manage_automations`-Tool, 6 Zeitplan-Modi, `Auto (Ontologie)`-Routing und Lauf-Transkripte.
- **[System-1 Entscheidungs-Middleware](docs/SYSTEM1_MIDDLEWARE_DE.md)**: Detaillierte Architektur, Datensatzgenerierung, Training in Colab und Sub-15ms lokale ModernBERT-INT8-Entscheidungs-Engine.
- **[Google Workspace Setup](docs/GOOGLE_WORKSPACE_SETUP_DE.md)**: Anleitung zur Konfiguration von Gmail, Kalender und Drive.
- **[Microsoft 365 Setup](docs/MICROSOFT_365_SETUP_DE.md)**: Anleitung zur Konfiguration von Outlook und OneDrive via Azure AD.
- **[Zahlungs-, Wallet- & Binance-Einrichtung](docs/PAYMENTS_SETUP_DE.md)**: Anleitung zur Konfiguration von Kreditkarten, EVM-Blockchain-Wallets und Binance-API-Handel (einschließlich Spot- und Demo-Konten).
- **[Skills Development Guide](docs/SKILLS_GUIDE_DE.md)**: Erfahre alles über Opt-Out-Berechtigungen, Progressive Disclosure (`ghost_load_skill`) und das Erstellen eigener KI-Skills.
- **[STT & TTS Setup](docs/STT_TTS_SETUP_DE.md)**: Konfiguriere lokale Spracherkennung und -synthese.
- **[Multi-Channel Setup](docs/CHANNELS_DE.md)**: Detaillierte Anleitung für Telegram, Discord, WhatsApp & Co.
- **[RPC API Referenz](docs/RPC_API_REFERENCE_DE.md)**: Vollständige Dokumentation der JSON-RPC 2.0 Schnittstelle (inklusive Automations, Ontologie, Kanban, E-Mail und ACP).
- **[VS Code Extension](docs/VSCODE_EXTENSION_DE.md)**: Offizielle Erweiterung für Visual Studio Code mit Seitenleisten-Chat, Modellwechsel, Sitzungsverwaltung und Editor-Aktionen.
- **[Chrome Extension](docs/CHROME_EXTENSION_DE.md)**: Offizielle Erweiterung für Google Chrome mit Side Panel Chat, Web-Kontext, Modell-Auswahl und Kontextmenü-Aktionen.
- **[Kanban & Task-Orchestrierung](docs/KANBAN_ORCHESTRATION_de.md)**: Funktionsweise des Multi-Agenten-Kanban, Ontologie-Routing, `/goal`, `/plan`, `/boost`, `/grill-me`, `/swarm`, `/teamwork`, `/agents`, `/browser`, `/review`, `/fix`, `/think` und `ghost_delegate_task`.
- **[Google Antigravity & ACP Anleitung](docs/ANTIGRAVITY_ACP_DE.md)**: Ghost mit Google Antigravity CLI (`agy`), Zed und Antigravity IDE mit Guarded Autopilot verbinden.
- **[Design-System-Richtlinien](DESIGN.md)**: Spezifikationen und Anpassungshandbuch für das visuelle Theme („The Monolith“).


---

## 🌟 Funktionen

- **Multi-Modell-Unterstützung**: Nutze Anthropic (Claude), OpenAI (GPT), Google (Gemini), DeepSeek, Mistral, Groq, Together AI, Perplexity, X.AI (Grok), Qwen, Moonshot, MiniMax, NVIDIA, Z.AI, Hugging Face oder Vercel AI Gateway — dazu OpenRouter und lokale Runtimes wie **LM Studio**, Ollama, llama.cpp, vLLM, LiteLLM und IPEX-LLM.
    - **Google Gemini 2.5 & 3**: Umfassende Unterstützung für Gemini 1.5, 2.0, 2.5 (`gemini-2.5-flash`) und Gemini 3 Modelle. Beinhaltet natives Multi-Turn Function Calling mit Erhaltung kryptografischer Thought-Signatures (`thought_signature`), automatischer Fallback-Absicherung (`skip_thought_signature_validator`) und sauberer Trennung interner Denk-Token (`reasoningContent`) von der sichtbaren Textausgabe.
    - **Multimodale Anhänge mit echter Fähigkeitserkennung**: Bilder, Audio, Video, PDFs, Text- und Code-Dateien im Chat anhängen. Ghost erkennt, was das gewählte Modell wirklich verarbeiten kann – Provider-Metadaten (OpenRouter, Ollama, LM Studio, llama.cpp), eine gepflegte Familientabelle oder ein expliziter Nutzer-Override – und zeigt die Quelle an. Dokumente werden als Text eingebettet und funktionieren so mit jedem Modell; nicht unterstützte Modalitäten werden erklärt statt still verworfen.
    - **Streaming & Reasoning-Modelle**: Echtzeit-SSE-Streaming mit HTTP-Client-Pooling (`HttpClientPool`), gebündeltem Chunk-Buffering (`StreamChunkCoalescer`), Envelope-Stream-Extraktion, paralleler Tool-Call-Akkumulation und dedizierter Unterstützung für Denk-Modelle (z. B. DeepSeek Reasoner, OpenAI o1/o3-mini).
    - **Tool-Call-Verlaufshygiene**: Automatisierte Bereinigung von Multi-Turn-Nachrichten für Anthropic-, Gemini- und OpenAI-Provider. Tool-Calls des Assistenten werden nur dann an die API übermittelt, wenn direkt eine zugehörige Tool-Response folgt. Dies verhindert Validierungsfehler beim Laden persistierter Verläufe.
    - **Lokale KI-Souveränität**: Vollständige Offline-Privatsphäre mit LM Studio, Ollama, vLLM und llama.cpp.
- **Coding-System (lokale CPU-Modelle, Ontologie-Routing & MCP)**:
    - **Ontologie-geroutete Endpunkte**: `InferenzEndpunkt`-Knoten für Ollama, llama.cpp, OpenAI-kompatible Server und native Provider – mit Kontextgröße, Schema-Modus (`native_tools`, `json_schema`, `gbnf`), FIM-Modus, Priorität und Kostenzone.
    - **Aufgabenbewusstes Routing (`Auto (Ontologie)`)**: Wählt den passenden lokalen Coding-Agenten anhand der Workspace-Sprachen, einer System-1-Intent-Prüfung und der Ontologie-Kanten; Multi-File-Architekturaufgaben werden auf den Online-Fallback eskaliert, wenn kein lokales Modell qualifiziert ist.
    - **Lazy MCP-Server, Plugin-Katalog & OAuth 2.1**: stdio- und Streamable-HTTP-Server über Ontologie-Knoten, Opt-in-Plugin-Bundles (`~/.ghost/plugins/*/mcp_config.json`, standardmäßig deaktiviert) und autorisierte Skills. Mit Progressive Disclosure (`mcp_list_servers`, `mcp_describe_server`, `mcp_call`), kuratiertem offiziellen Preset-Katalog (**Context7**, **Playwright**, **GitHub**, **PostgreSQL**, **Supabase**, **Slack**), Vault-Key-Isolation (`forwardVaultEnv: false`, Wallet-/`mcp_oauth_*`-Keys gesperrt), OAuth 2.1 (PKCE S256, RFC 9728/8414/7591, `401`-Refresh-Retry), `roots`-Sandbox sowie HITL und System-1-Risikobewertung.
    - **Verifiziertes Patchen & Coding-Tools**: `apply_patch` mit atomaren `SEARCH/REPLACE`-Blöcken, Analyzer-/Linter-Verifikation (`coding.maxVerifyAttempts`), `ghost_coding_route`, `ghost_lookup_docs`, `mcp_list_servers`, `mcp_describe_server` und `mcp_call`.
    - **Vollständig konfigurierbar**: Master-Schalter, Routing, Verifikation, MCP-Lifecycle und Nebenläufigkeitsgrenzen unter **Einstellungen → Toolbox → Coding & MCP**; `coding.enabled: false` stellt das Verhalten vor dem Coding-System exakt wieder her.
- **Multi-Agenten-Kanban-System**:
    - **Task-Orchestrierung**: Phase 3 der Aufgaben-Orchestrierung mit automatisierten Statusübergängen.
    - **Abhängigkeiten**: Aufgaben können von anderen Aufgaben abhängen (`dependsOnIds`), was komplexe Projekt-Workflows ermöglicht.
    - **Automatisierte Ausführung**: Der Hintergrund-`TaskOrchestrator` verschiebt Aufgaben automatisch vom "Backlog" nach "To Do", sobald die Voraussetzungen erfüllt sind.
    - **Zielorientierte Ausführung (`/goal`)**: Nachrichten, die mit `/goal` beginnen, erstellen automatisch eine Kanban-Aufgabe. Der Agent startet eine autonome Schleife mit mehreren Schritten zur Erreichung des Ziels und aktualisiert den Status sowie die Kommentare. Nach erfolgreichem Abschluss wird die Aufgabe auf `done` (erledigt) gesetzt, bei Fehlern auf `review` (Überprüfung) mit detaillierten Fehlerspuren.
    - **Strukturierter Planungsmodus (`/plan`)**: Nachrichten, die mit `/plan` beginnen, erstellen eine Kanban-Aufgabe und weisen den Agenten an, eine schreibgeschützte Architekturanalyse und eine schrittweise Roadmap zu erstellen, ohne den Codebestand vorab zu verändern. Nach Fertigstellung wechselt die Aufgabe in den Status `review` (Überprüfung) zur Begutachtung durch den Nutzer oder zur `/goal`-Ausführung.
    - **Multi-Agent Deep Reasoning (`/boost`)**: Startet 3 parallele, schreibgeschützte Spezialisten-Perspektiven (Architektur, Sicherheit/Risiken, Verifikation) mit tiefem Knowledge Graph (`maxDepth: 4`) und synthetisiert ein einheitliches Ergebnis (`⚡`-Kanban-Task).
    - **Interaktives Anforderungs-Interview (`/grill-me`)**: Sticky Read-Only-Interviewmodus, der zuerst die Codebasis prüft und gezielte Rückfragen samt Antwortvorschlägen (`(Empfohlen)`) vor Arbeitsbeginn stellt.
    - **Swarm Board (`/swarm` & `/swarm board`, Vollbild `Alt + S`)**: Startet Koordinator, parallele Worker und einen dedizierten Read-Only-Prüfer auf einem gemeinsamen Live-Message-Board (`SwarmBoardScreen`) inkl. User-Steering und Vollbild-Shortcut `Alt + S`.
    - **Kollaborative Projektteams (`/teamwork`)**: Orchestriert umfangreiche Mehrphasen-Projekte lokal als ontologie-geroutete Kanban-Pipeline (`🤝`-Tasks mit `dependsOnIds`).
    - **Agent Manager (`/agents`) & Browser-Subagent (`/browser`)**: `/agents` öffnet direkt den Agent Manager inkl. Live-Subagenten-Ansicht (`ActiveSubagentsTab` über `ActiveRunTracker`); `/browser` delegiert Websuche, UI-Tests, DOM-/Konsolen-Debugging und Screenshots an einen isolierten `browser_*`-Browser-Subagenten.
    - **Slash-Command-Autovervollständigung**: Das Eingeben von `/` im Chat-Feld öffnet ein interaktives Befehlsmenü mit Badges, Beschreibungen und Sofortausführung für `/agents` und `/swarm board`.
    - **Schreibgeschütztes Code- & Architektur-Audit (`/review`)**: Nachrichten mit `/review` injizieren vor dem Turn automatisch einen `git status`-/`git diff`-Snapshot und prüfen Änderungen oder Dateien strikt schreibgeschützt gegen `GEMINI.md` (Layer-Trennung, ObjectBox-Stub, System-1/HITL, DE/EN-Lokalisierung, Monolith-Tokens). Die Ausgabe liefert strukturierte `Blocker`, `Warnungen` und `Tipps` ohne Kanban-Task oder Dateiänderungen.
    - **Fokussierte Fehlerbehebung (`/fix`)**: Nachrichten mit `/fix` erstellen einen `🔧`-Kanban-Task, routen per Ontologie bevorzugt an einen Coding-Spezialisten, analysieren Fehler, Stacktraces oder `/review`-Befunde und setzen den Fix inklusive Verifikation (`dart analyze` / Tests) ohne vorherige Plan-Pause um.
    - **Tiefes Reasoning & Trade-off-Analyse (`/think`)**: Nachrichten mit `/think` erzwingen ein strikt schreibgeschütztes, mehrstufiges Durchdenken komplexer Architektur- oder Designfragen unter vertieftem Einbezug des Knowledge Graphs (`maxDepth: 4`) und liefern Optionen, Risiken, Edge-Cases sowie eine klare Empfehlung ohne Codeänderungen oder Kanban-Tasks.
    - **Ontologiegestütztes Multi-Agent-Routing & Delegation**:
        - **Automatische Kompetenz-Ableitung (`HAT_KOMPETENZ`)**: Leitet Domänenkompetenzen im Knowledge Graph automatisch aus expliziten `competencies`-Tags, Profil-/Prompt-Schlüsselwörtern (`AgentDomainTaxonomy`) und erlaubten Skill-Domänen (`DARF_NUTZEN` → `GEHOERT_ZU_DOMAIN`) ab.
        - **Intelligentes Slash-Command- & Kanban-Routing**: Der `TaskOrchestrator` bewertet alle aktiven Agenten anhand von Kompetenz-, Skill- und Namens-Treffern sowie aktueller Auslastung und weist `/goal`, `/plan`, `/fix`, `/review`, `/think` sowie `Auto (Ontologie)`-Aufgaben automatisch dem passendsten Spezialisten zu.
        - **Dynamische Sub-Task-Delegation (`ghost_delegate_task`)**: Ermöglicht es Agenten, komplexe Teilaufgaben gezielt an den bestbewerteten Spezialisten im Knowledge Graph zu delegieren – inklusive `dry_run`-Routing-Vorschau und Rekursionstiefen-Schutz (`maxDelegationDepth`).
- **Native ObjectBox-Ontologie & Knowledge-Graph-Memory**: Strukturiertes symbolisches Langzeitgedächtnis ergänzend zu Vektor-RAG und Standard-Speicher.
    - **T-Box- & A-Box-Regeln**: Nativer ObjectBox-Graph (`OntologyRelationDef`, `OntologyNode`, `OntologyEdge`) mit funktionalen Prädikaten (z. B. `WOHNT_IN`, `HEISST`, `ARBEITET_BEI`, die ältere Werte automatisch ersetzen) und transitiven Prädikaten (z. B. `LIEGT_IN`, `TEIL_VON`, `BENOETIGT_SKILL`) für Multi-Hop-Inferenz.
    - **Automatische Faktenerkennung mit System-1 Memory-Poisoning-Schutz**: Pre-Turn-Kontextinjektion (`[KNOWLEDGE GRAPH]`) und asynchrone Post-Turn-Faktenextraktion (`OntologyExtractor`), streng abgesichert durch System-1-Sicherheitsprüfungen (`system1Middleware`, Injection-/HITL-Flags) sowie übersprungen für interne Läufe (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_`) und schreibgeschützte Slash-Modi (`/review`, `/think`, `/grill-me`, `/boost`).
    - **Graph-Werkzeuge**: Agenten können strukturierte Fakten direkt über `ghost_ontology_assert` und `ghost_ontology_query` speichern und traversieren.
    - **Interaktive Graph-Ansicht, Multi-Hop-Inspector & SFT-Dataset-Export/-Import**: Interaktive Oberfläche unter **Einstellungen → Toolbox → Speicher → Ontologie** mit Wechsel zwischen Listenansicht und **interaktivem Force-Directed Node-Graph** (`OntologyGraphView` mit Pan/Zoom, Dragging, Detail-Inspektor und Vollbild), Filtern (`Alle`, `Persönlich`, `Governance`, `Regeln`), getrennter Zählung persönlicher vs. System-Kanten (`personalEdges` / `governanceEdges`), 1–4-Hop-Abfragen, Export/Import von Unsloth- & HuggingFace-JSONL-Trainingsdatensätzen (inkl. **Public-Anonymisierung** und **Private-Preset**), sicherem Zurücksetzen persönlicher Fakten bei Erhalt der System-/Skill-Verknüpfungen sowie JSON-/ZIP-Backups (`ontology`-Sektion mit Hot-Restore ohne Neustart).
- **Memory Engine (RAG & Standard)**: Erweitere das Wissen deines Agenten durch lokale Vektor- und Stichwortspeicher.
    - **Standard Memory**: Stichwortbasiertes, verschlüsseltes lokales Gedächtnis (Hive). Informationen werden sicher gespeichert und über exakte Treffer abgerufen.
    - **RAG Memory (ObjectBox)**: Retrieval-Augmented Generation mit semantischer Vektorsuche, betrieben durch eine hochleistungsfähige lokale ObjectBox-Datenbank.
    - **Projektisoliertes Workspace-RAG**: Indiziert automatisch Dateien im Ordner `rag` innerhalb jedes aktiven Workspace-Verzeichnisses. Klartextdateien (`.txt`, `.md`, `.json` usw.) und PDFs werden pro kanonischem `workspacePath` gespeichert, sodass Projektwechsel keinen fremden Index löschen oder vermischen.
    - **Shortest-Job-First (SJF) Indizierung**: Zu indizierende Dateien werden nach Größe sortiert. Kleine Dateien werden sofort indiziert, was eine sofortige Verfügbarkeit von leichten Dokumenten garantiert, während große Dateien im Hintergrund verarbeitet werden.
    - **Lokaler Datenschutz**: Workspace-RAG ist auf lokale Embedding-Provider (z. B. Ollama, LM Studio) beschränkt, um sicherzustellen, dass keine vollständigen Dokumente an externe Cloud-APIs gesendet werden.
    - **Automatische Embeddings**: Wenn ein OpenRouter-API-Schlüssel vorhanden ist, nutzt RAG Memory standardmäßig das kostenlose Modell `nvidia/llama-nemotron-embed-vl-1b-v2:free`.
    - **Langzeitgedächtnis**: Der Agent kann wichtige Fakten speichern und später mittels semantischer Suche wiederfinden.
- **Google Workspace Integration**:
    - **Gmail**: E-Mails lesen, suchen, **löschen** (Papierkorb) und **neue E-Mails senden**.
    - **Kalender**: Termine auflisten, **neue Events hinzufügen** und **Events löschen**.
    - **Google Drive**: Dateien suchen, auflisten und **löschen**.
- **Microsoft 365 / Outlook Integration**:
    - **Outlook Mail**: E-Mails lesen, suchen und **senden** via Microsoft Graph.
    - **Outlook Kalender**: Termine auflisten und **neue Events hinzufügen**.
    - **OneDrive**: Dateien in deinem Cloud-Speicher suchen und auflisten.
- **Google Antigravity & ACP (Agent Client Protocol)**:
    - **Standalone ACP Server (`bin/ghost_acp.dart` / `ghost_acp`-Binary)**: Headless STDIO- und Multi-Client-WebSocket-JSON-RPC-2.0-Server mit geteiltem `~/.ghost/ghost.json`-State (oder `--isolated` / `--state-dir`), Multi-Provider-Vault/Env-Fallback, Per-Turn-Workspace-Scoping sowie voller Parität für Automations, Swarm, Slash-Modi (`/swarm`, `/boost`, `/teamwork`, `/browser`, `/plan`, `/fix`, `/review`, `/think`, `/grill-me`) und `HAT_KOMPETENZ`-Ontologie-Routing.
    - **Guarded Autopilot**: Antigravity-konforme Bestätigungsstufen (`reviewMode` vs. `autoAccept`) für Datei-Patches und Terminalausführungen.
    - **Workspace-RAG Context Provider**: Projektisolierte ObjectBox-Vektorsuche & Knowledge-Graph-Fakten als ACP Context-Provider (`ghost.workspace_rag`), um Codebasis-Kontext direkt in Prompts einzuspeisen.
    - **Kanban-to-Task Bridge**: Übersetzt Antigravity-Mehrschritt-Pläne nahtlos in verknüpfte Ghost-Kanban-Pipelines mit bidirektionaler Statussynchronisation.
    - **Registrierte Tools**: Exportiert Ghost-Fähigkeiten (`ghost_apply_patch`, `ghost_workspace_rag`, `ghost_kanban_pipeline`, `ghost_vault_keys`, `ghost_exec`, `ghost_web_search`) als native Antigravity-Tools.
- **Visual Studio Code & Google Antigravity IDE Integration**:
    - **Rechte Seitenleiste**: Nahtlose Einbettung als eigener Tab in der Auxiliary Bar neben Antigravity und Chat.
    - **Antigravity IDE Kompatibilität**: Vollständig kompatibel mit der Google Antigravity IDE (VS Code Fork) und Standard VS Code.
    - **Guarded Autopilot Integration**: Review-Modus-Dialoge mit integriertem Diff-Viewer und Bestätigungs-Gating vor Dateiänderungen.
    - **Dynamischer Workspace Sync**: Verzögerungsfreie Dateisynchronisation und Statusabgleich mit Ghosts internem State.
    - **Editor-Aktionen**: Rechtsklick-Menü (`👻 Ghost AI`) für Code-Erklärung, Refactoring, Unit-Test-Generierung und automatische Linter-Fehlerbehebung.
    - **Echtzeit-Streaming**: Live-Token-Streaming (`agent.stream`) und Aktivitätsanzeigen für Tool-Ausführungen (`agent.activity`).
- **E-Mail-Integration**:
    - **IMAP/SMTP-Support**: Konfiguriere mehrere Standard-E-Mail-Konten direkt in den Einstellungen (verschlüsselte Speicherung der Zugangsdaten).
    - **Hintergrund-Synchronisierung**: Der Hintergrund-`EmailPoller` synchronisiert Postfächer automatisch und speichert E-Mails lokal zwischen.
    - **KI-Verarbeitung**: Automatische E-Mail-Analyse durch KI, inklusive Priorisierung, Dringlichkeitsprüfung, Spam-Filterung, Erkennung von Terminen und Generierung von Antwortentwürfen im bevorzugten Schreibstil des Nutzers.
    - **Anhänge**: Liste und lade E-Mail-Anhänge direkt in deinen Workspace herunter.
- **Erweiterbare Skills & Progressive Loading (Opt-Out)**:
    - **Opt-Out-Skill-Zugriff (`disabledSkills`)**: Alle Agenten (Standard- und Custom-Agenten) erhalten standardmäßig Zugriff auf alle installierten Skills und können einzelne Skills gezielt über `disabledSkills` abwählen (synchronisiert als `DARF_NUTZEN`-Kanten im Ontologie-Graphen).
    - **Token-sparendes On-Demand-Laden (`ghost_load_skill`)**: Im System-Prompt wird nur ein kompakter `[AVAILABLE SKILLS]`-Index injiziert; vollständige `SKILL.md`-Anleitungen, `.venv`-/Node-/MCP-Laufzeitpfade, `BENOETIGT_SKILL`-Abhängigkeiten und `ERFORDERT_HITL`-Richtlinien werden erst bei Bedarf über `ghost_load_skill` geladen.
    - **Modulares System**: Laden und Verwalten von Skills zur Erweiterung der Fähigkeiten des Agenten.
    - **Agenten-spezifische Skills**: Aktiviere oder deaktiviere Funktionen für spezifische Agenten-Profile.
    - **UI-basierte Erstellung**: Erstelle neue Skills direkt in der App mithilfe von vordefinierten Vorlagen (Python/Node.js).
    - **Polyglot Runtimes**: Automatisches Management von **Python (venv)** und **Node.js (node_modules)** Umgebungen für Skills.
    - **MCP Server Support**: Direkte Integration von Model Context Protocol Servern als Ghost Skills.
- **Design Systems**:
    - **Zentrale Verwaltung**: Verwalte mehrere visuelle Themes in einem dedizierten Einstellungs-Hub.
    - **Markdown-basiertes Styling**: Erstelle und bearbeite Design-Systeme mit einem einfachen, strukturierten Markdown-Format (`DESIGN.md`).
    - **Backup & Restore**: Sichere deine Design-Systeme und stelle sie auf jeder Ghost-Instanz wieder her.
    - **Einheitliches Branding**: Wende ein konsistentes Look-and-Feel auf alle Agenten mit standardisierten Design-Tokens basierend auf der "The Monolith"-Ästhetik an.
- **Erweiterte Werkzeuge**:
    - **Interaktive Shell**: Ausführung von Shell-Skripten und Python-Code direkt durch den Agenten.
    - **Websuche & Headless-Browser (`BrowserTool`)**: Integrierte Websuche via DuckDuckGo sowie Puppeteer-Browser-Automatisierung (`goto`, `waitForSelector`, `click`, `type`, `getText`, `evaluate`, `inspectDom`, `getConsoleLogs`, `getPageInfo`, `screenshot`).
    - **Dateisystem & Symlink-gehärtete Sandbox**: Vollständiger Zugriff zum Lesen, Schreiben und Verwalten lokaler Dateien strikt innerhalb des aktiven Workspaces bzw. Projektordners – inklusive Symlink-Auflösung (`resolveSymbolicLinksSync()`) und Fail-Closed-Blockade bei kaputten Symlinks oder Pfadausbrüchen.
    - **GitHub**: Integration zur Verwaltung von Repositories und Issues.
    - **Chat-Suche (Strg+F)**: Schnelle Suche innerhalb einer Sitzung mit Echtzeit-Hervorhebung und interaktiver Navigation.
- **Multi-Messenger-Unterstützung**:
    - **13 Kanäle**: Verbinde deinen Agenten mit Telegram, Discord, WhatsApp (Meta), Slack, Signal, iMessage (BlueBubbles), MS Teams, Google Chat, Matrix, Nextcloud Talk, Tlon/Urbit, Zalo und WebChat.
    - **Intelligente Suche & Sortierung**: Verwalte deine Kommunikationskanäle mühelos mit integrierten Suchfiltern und automatischer Gruppierung nach Status.
    - **Resiliente Verbindungen**: Verbesserte Stabilität für Messaging-Gateways (wie Telegram) durch automatische Verbindungswiederherstellung und automatische Bereinigung von Tokens/Zugangsdaten.
    - **DM-Richtlinien**: Granulare Kontrolle darüber, wer deinem Bot schreiben darf (Pairing, Allowlist, Open, Disabled).
    - **Sprachnachrichten & Lokales Diktieren**: Unterstützt das Empfangen/Senden von Sprachnachrichten und bietet eine **hochperformante lokale Offline-Diktierfunktion** (Whisper `base` via Sherpa-ONNX) direkt in der App.
- **Automations & Geplante Workflows**:
    - **Eigener Automations-Arbeitsbereich**: Direkt über die Seitenleiste (**Automations**) erreichbar – inklusive Echtzeit-Suche, Aktiv/Pausiert-Schaltern, Status-Badges und sofortigem manuellem Start (`Run Now`).
    - **`+ Create with Prompt`-KI-Assistent**: Beschreibe einen wiederkehrenden Ablauf in natürlicher Sprache; Ghost generiert Titel, exakten ungerundeten Zeitplan, detaillierte Instructions und passende Ontologie-Zuweisung automatisch.
    - **Lesbarer Zeitplan-Picker**: Unterstützt **Täglich**, **Werktags** (mehrere Uhrzeiten), **Wöchentlich**, **Stündlich**, **Intervall** (1–59 Min. / 1–24 Std.) oder **Custom Cron** inklusive Live-Validierung und Vorschau der nächsten 3 Ausführungszeiten.
    - **Ontologie-Routing & Modell-Overrides**: Wähle **`Auto (Ontologie)`** für dynamische Spezialisten-Auswahl pro Lauf (oder weise gezielt einen Agenten samt Provider-/Modell-Override zu).
    - **Persistente Run-Historie & Vollständige Transkripte**: Prüfe Status, Dauer, zugewiesenen Agenten/Modell und Zusammenfassung jedes Laufs – ein Klick öffnet das komplette `auto_*`-Chat-Transkript (getrennt von der regulären Chat-Liste), komplett im ZIP-Backup (`automations`) gesichert.
    - **Agenten-Tool (`manage_automations`) & Sicherer Fallback**: Agenten können Automations direkt im Chat auflisten, erstellen, aktualisieren, pausieren, löschen und ausführen (`ManageAutomationsTool`); `cronSchedule`-Angaben an Custom-Agenten werden automatisch in `AutomationManager` überführt, und beim Löschen eines Custom-Agenten fallen betroffene Automations sicher auf `Auto (Ontologie)` zurück.
- **Privacy & Security**:
    - **System-1 Entscheidungs-Middleware**: Ultraschnelle nicht-autoregressive Cross-Encoder-Engine (`ModernBERT INT8 ONNX`) für Sub-15ms Entscheidungen auf lokaler CPU. Umfasst vorgelagerte Blockierung von Prompt-Injections und Jailbreaks, Phishing- & Krypto-Drainer-Erkennung, dynamisches Risiko-Scoring für Tool-Argumente (prüft vollständige Shell-Befehle, Beträge und Verträge) sowie semantische HITL-Freigabeprüfung (unterscheidet zuverlässig zwischen Bestätigung und Ablehnung).
    - **Human-In-The-Loop (HITL) & Session-bezogene Skill-Freigaben**: Sensible Aktionen (Dateisystem, Terminal, Web-Zugriff) müssen über interaktive **JA / NEIN Buttons** direkt im Chat bestätigt werden. Berechtigte unkritische Skills (`SkillHitlMatcher`) binden nach einmaliger Bestätigung enge Ausführungssignaturen (`skillDir`, schreibgeschütztes `httpCli` oder `browserHost`) an die laufende Chat-Sitzung – sichtbar und jederzeit mit 1 Klick widerrufbar über ein Badge im Chat-Header (`agent.revokeSessionSkillApproval`), während `ERFORDERT_HITL`-, `high`/`critical`- und `finance`/`security`-Skills sowie Zahlungs- und Schreibtools stets geschützt bleiben.
    - **Sicherheits-Audit-Protokolle**: Verfolge und überprüfe alle sicherheitsrelevanten Aktionen und Ereignisse direkt in der Benutzeroberfläche.
    - **Prompt-Härtung**: Fortschrittliche System-Prompts schützen den Agenten vor Jailbreaks und Anweisungen, die versuchen Sicherheitsregeln zu umgehen.
    - **Netzwerk-Einschränkung & Aktionslimit**: Komplette Isolation ausgehender Web-Tools sowie Remote-Coding-Eskalationen bei hoher Sicherheitsstufe, ergänzt durch ein konfigurierbares Aktionslimit pro Turn (`maxIterations`) und Bestätigungsdialoge beim Deaktivieren von HITL/System-1 für sensible Skills.
    - **Sicherer Tresor**: API-Schlüssel, Agenten-Konfigurationen und Memory-Einstellungen sind mit AES-256-GCM verschlüsselt und nur auf deinem Rechner gespeichert.
    - **KI-Anbieter-Suche & Maskierung**: Sensible API-Schlüssel werden standardmäßig maskiert und können einfach über einen Filter gefunden werden.
- **Autonome Zahlungen & Budget**:
    - **Zahlungsabwicklung**: Agenten können im Auftrag des Benutzers Online-Transaktionen durchführen (über das Tool `execute_payment`), sofern die Kreditkartendaten im verschlüsselten Tresor hinterlegt sind.
    - **Budgetgrenzen**: Das Limit und Guthaben werden über `BillingConfig` verwaltet. Transaktionen über dem Limit schlagen fehl, und der Nutzer wird zum Aufladen benachrichtigt.
    - **HITL-Freigabe**: Sofern die autonome Abrechnung nicht explizit aktiviert ist, erfordern alle Zahlungsfreigaben eine manuelle Bestätigung im Chat.
    - **Kreditkarten-Transaktionen**: Lokale Speicherung des Kreditkarten-Transaktionsverlaufs (SUCCESS/FAILED) mit scrollbarem Verlauf und automatischen Benachrichtigungen.
    - **Web3- & Krypto-Integration**: Anbindung dezentraler Krypto-Wallets über das **Reown AppKit** (ehemals WalletConnect) zur Anzeige von ERC-20-Token-Guthaben und Durchführung von Krypto-Aufladungen direkt in der App.
    - **Agenten-EVM-Wallet (Autonome Blockchain-Zahlungen)**: Konfiguration eines Private Keys im verschlüsselten Tresor (`agent_wallet_private_key`), damit der Agent selbstständig Zahlungen (`execute_blockchain_payment`) und Token-Swaps (`execute_token_swap`) auf Ketten wie BSC, Polygon und Ethereum ausführen kann.
    - **Binance & Demo-Trading**: Integration von Binance-Spot- und Demo-Trading-APIs (`binance_get_balances`, `binance_get_ticker`, `binance_create_order`, `binance_demo_get_balances`, `binance_demo_create_order`), mit denen Agenten Guthaben abfragen, Ticker prüfen und echte oder simulierte Orders erteilen können.
- **Token-Verbrauchsüberwachung**: Behalte den Überblick über Eingabe- und Ausgabe-Token jeder Sitzung, um KI-Nutzung und Kosten zu kontrollieren.
    - **Echtzeit-Monitoring**: Präzise Token-Zählung direkt aus den Metadaten der Modellantworten.
    - **Gesamtverbrauch**: Integrierter "Usage Provider" zur Verfolgung des kumulativen Verbrauchs über Sitzungen hinweg.
    - **Verschlüsselte Datenbank**: Chat-Sitzungen und Avatare werden in einer lokalen Hive-Datenbank mit zusätzlicher Verschlüsselung gespeichert.
    - **Avatar-Management**: Bilder werden direkt in der Datenbank gespeichert, um maximale Privatsphäre zu gewährleisten.
    - **Selbstgehostet**: Volle Kontrolle über deine Daten und die Codebasis.
- **Moderne Benutzeroberfläche & Sitzungsverwaltung**:
    - **"The Monolith" Design**: Eine minimalistische, kontrastreiche Benutzeroberfläche im Stil von "Ghost Minimalist Noir" für ein ablenkungsfreies Erlebnis.
    - **Smartes Auto-Titling & Copy-UX**: Automatische Generierung prägnanter 4–6-Wort-Sitzungstitel (`SessionTitleGenerator`) mit Schutz manueller Umbenennungen (`isTitleManual`), sowie nahtlose mehrzeilige Textauswahl und 1-Klick-Kopierbuttons in Nachrichtenblasen.
    - **Ordner-Organisation & Batch-Löschung**: Gruppiere Chats in Ordnern und lösche komplette Sitzungsverläufe unwiderruflich von der Festplatte – ohne dass gelöschte Transkripte nach Neustarts wieder auftauchen.
    - **Intelligenter Auto-Scroll**: Kontextbewusstes Viewport-Tracking, das deine Leseposition bei der Verlaufsansicht respektiert und nur bei neuen Eingaben oder aktivem Streaming am Chat-Ende automatisch mitscrollt.
    - **Chat-, Kanban-, Swarm-Board-, Automations- & E-Mail-Navigation**: Schneller Zugriff auf Konversationen, Kanban-Tasks, das 4-Tab-Swarm-Board v2 (**Übersicht**, **Board** mit Channels & Steering, **Mitglieder**, **Hive**-`@mention`-Graph, `Alt + S` Vollbild), geplante Automations (inkl. `/automation`-Befehl) und E-Mails direkt über die Seitenleiste oder klickbare `ghost://open/...`-Links im Chat.
    - **Built-in Skills (16), Plugin-Bundles, Lifecycle-Hooks & Rules**: 16 eingebettete Built-in-Skills (`user > plugin > builtin`, u. a. `ghost-guide`, `ghost-automation`, `ghost-swarm`, `ghost-plugin`, `ghost-generative-ui`, `ghost-mcp-apps`), umschaltbare Plugin-Bundles (`~/.ghost/plugins/`), `runInShell: false`-Lifecycle-Hooks (`hooks.json` mit Workspace-Trust-Gate nach System-1/HITL) sowie automatisches Laden von `GEMINI.md`/`AGENTS.md` (nur in expliziten Projekt-Workspaces) und Plugin-`rules/*.md` (48 KB/Datei, 96 KB Gesamtbudget).
    - **Session-Tools, Generative UI & MCP Apps**: Erweiterte Session-Verwaltung (`session_search`, `session_create`, `session_rename`, HITL-geschütztes `session_delete`) sowie CSP-geschützte HTML/SVG-Widgets (`ghost_render_widget`, 64 KB Limit) und MCP-`ui://`-Ressourcen (`ghost_mcp_list_resources`, `ghost_mcp_read_resource`).
    - **Code / Projekte (Multi-Workspace-Manager)**: Einklappbarer Seitenleisten-Bereich unterhalb von *Automations*, um lokale Projektordner hinzuzufügen, neue Projekte anzulegen (inkl. optionalem `git init`), Live-Git-Branches anzuzeigen, den aktiven Workspace über ein interaktives Chat-Header-Badge umzuschalten, Chats pro Projekt zu filtern und Einträge aus Ghost zu entfernen, ohne lokale Dateien zu löschen.
    - **Code-Darstellung**: Hebt Code-Blöcke hervor und formatiert sie für eine bessere Lesbarkeit.
    - **Einstellungszentrale**: Verwalte alle Konfigurationen zentral über eigene Reiter für **Profil**, **Agenten-Profile** (`Haupt-Agent`, `Eigene Agents`), **API-Verwaltung**, **Integrationen**, **Kanäle**, **Zahlungen**, **Toolbox** (`Skills`, `Design Systems`, `Speicher` & Ontologie, `Browser`, `Dateisystem`, `Coding & MCP`, `Plugins`), **Sicherheit**, **Gateway** und **Zurücksetzen**.
- **System-Stabilität & Wartung**:
    - **Gateway-Status & Live-Logs**: Echtzeit-Überwachung der Gateway-Leistung, verbundener Clients und Systemprotokolle direkt in der App.
    - **Sicherer Shutdown**: Robuster Hintergrund-Shutdown-Prozess, der sicherstellt, dass alle Datenbanken sauber geschlossen werden, bevor das System beendet oder zurückgesetzt wird.
    - **Backups mit Token-Erhalt**: Deine API-Token werden sicher im Backup gespeichert und beim Restore automatisch wieder in den Tresor importiert.

---

## 📜 Lizenz

Veröffentlicht unter der freizügigen [MIT-Lizenz](LICENSE), die dir volle Freiheit gibt, den Code zu ändern und ohne Einschränkungen zu verteilen.
