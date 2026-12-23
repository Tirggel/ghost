# Ghost

<p align="center">
  <img src="assets/icons/logo/ghost.png" width="150" alt="Ghost Logo">
</p>

> [!WARNING]
> **Beta Version & Security Notice**: Ghost is currently in **Beta**. While core features are stabilizing, the software is still under active development and may contain bugs.
>
> *   **AI Risks**: AI models can "hallucinate" (presenting false information as facts).
> *   **Security**: Prompt injection attacks are possible, where the AI might be manipulated into performing unintended actions through malicious inputs.
> *   **Accounts & Data**: Use Ghost exclusively with **test accounts** for connected services (APIs, Google Workspace, etc.). Never use your primary or production accounts.
> *   **Disclaimer**: Use at your own risk in a **safe, isolated environment**. No responsibility or liability is accepted for any damage, data loss, or unintended actions performed by the AI.

**Version 0.6.1 (Beta)** &nbsp; &bull; &nbsp; [Developer Website](https://aquawitchcode.dev/) &nbsp; &bull; &nbsp; [Deutsch](README_de.md)

**Ghost** is a lightweight, self-hosted personal AI assistant built with Google's [Dart](https://github.com/dart-lang) and [Flutter](https://github.com/flutter) technologies.

### 🏗️ Architecture at a Glance

Ghost features a modern, integrated architecture:
- **Integrated Engine**: A high-performance backend managing AI agents, memory, and tools—built directly into the Flutter application.
- **Multi-Workspace / Code Projects**: Register local project folders or scaffold new ones (with optional `git init`), inspect live Git branches, switch workspaces per chat without mutating concurrent sessions, isolate Workspace RAG per project, and enforce symlink-hardened filesystem sandboxing.
- **Coding System (Local CPU Models & MCP)**: Ontology-routed inference endpoints for Ollama, llama.cpp and OpenAI-compatible servers, language-aware MCP tooling, and verified `SEARCH/REPLACE` patches for autonomous coding on local hardware.
- **Sleek UI**: A minimalist, high-performance interface for Desktop (Linux, macOS, Windows) and Web.
- **Agents & Skills**: Extensible AI capabilities via a modular, Markdown-based system with **Opt-Out Progressive Skill Loading** (`disabledSkills` & on-demand `ghost_load_skill`).
- **Kanban, Swarm & Task Orchestration**: Integrated Multi-Agent Kanban system for automated task management, dependency tracking (`dependsOnIds`), autonomous `/goal`, `/plan`, `/fix`, `/boost`, and `/teamwork` loops, a live **Swarm Board** (`/swarm`, `/swarm board`), and **Ontology-Driven Multi-Agent Routing & Delegation** (`HAT_KOMPETENZ`, `ghost_delegate_task`).
- **Automations & Scheduled Workflows**: Dedicated Automations workspace with human-friendly schedule modes, `+ Create with Prompt` AI drafting, the **`manage_automations`** agent tool, dynamic `Auto (Ontology)` agent routing, provider/model overrides, and persistent run logs with full chat transcripts.
- **Design Systems**: Centralized theme management with custom branding, Markdown-based styling ("The Monolith"), and unified token distribution.
- **Memory Engine**: Triple-layer local knowledge powered by Hive (standard), ObjectBox (Workspace & long-term RAG), and a **Native ObjectBox Ontology & Knowledge Graph** (T-Box/A-Box rules, multi-hop inference, Interactive Node-Graph Explorer, and Unsloth/HuggingFace JSONL SFT export/import).
- **System-1 Decision Middleware**: Ultra-fast, non-autoregressive local ModernBERT INT8 ONNX engine for sub-15ms pre-flight security checks, categorical choice routing, tool payload risk scoring, smart HITL intent verification, and Memory-Poisoning protection.
- **Google Antigravity & ACP**: Native Agent Client Protocol (ACP) adapter over STDIO and WebSocket, connecting Ghost as an autonomous coding agent to Antigravity CLI (`agy`), Antigravity IDE, and Zed.

---

## 🚀 Installation & Setup

> 💡 **Tip**: If you just want to use Ghost, download the ready-to-run desktop release for **Linux**, **Windows**, or **macOS** from **[GitHub Releases](https://github.com/Tirggel/ghost/releases)** (or locally from **[ghost-releases](./ghost-releases)**), unpack it, run the bundled **install script**, and launch Ghost 😊

### ⚡ One-Step Setup (Prebuilt Release)

Each release archive includes a platform installer that automatically installs required OS runtimes (including **Microsoft Visual C++ Redistributable x64 DLLs** on Windows, GTK3/ALSA/secret runtimes on Linux, and Gatekeeper unblocking on macOS), **ObjectBox (`6.0.0-rc`)**, **FFmpeg**, **Python 3.10–3.13** (`scripts/.venv` + all requirements), and downloads the **System-1 ONNX model** into `scripts/models/`:

- **Windows:** Double-click `install.bat` (or run `powershell -ExecutionPolicy Bypass -File .\install.ps1 -Start`), then launch `ghost.exe`.
- **Linux:** Run `chmod +x install.sh && ./install.sh --start` (or `./ghost` afterwards).
- **macOS:** Run `chmod +x install.sh && ./install.sh --start` (or open `Ghost.app` afterwards).

To build from source or configure optional components manually, follow our detailed installation guide:

👉 **[Installation & Setup Guide (English)](docs/installation/INSTALLATION_EN.md)**
👉 **[Installs- & Setup-Anleitung (Deutsch)](docs/installation/INSTALLATION_DE.md)**

### 🪄 First Start: Easy Setup
Ghost is designed to be plug-and-play. On your first start, an interactive **Setup Wizard** will guide you through the configuration.

If you are building from source, simply run:
```bash
flutter run
```

> [!IMPORTANT]

> **Review your security settings after the first install!**
> After a reset, all security settings are reset to **level "none" (everything disabled)**.
> Once the app is running, navigate to **Settings → Security** and configure them to your needs:
>
> | Setting | Description | Recommendation |
> |---|---|---|
> | **Human-In-The-Loop (HITL)** | Requires confirmation before sensitive actions | ✅ Enable |
> | **Prompt Hardening** | Protects against jailbreaks & prompt injection | ✅ Enable |
> | **System-1 Middleware** | Sub-15ms local ModernBERT INT8 model for pre-flight safety & smart HITL | ✅ Enable (if model present) |
> | **Network Restriction** | Isolates web tools at high security level | ⚠️ As needed |
> | **Prompt Analyzers** | Advanced analysis of incoming prompts | ⚠️ As needed |
>
> For normal use, at least **level "medium"** is recommended (HITL + Prompt Hardening active).

### 🪄 Setup Wizard & System Restore
For new users, Ghost includes an interactive **Setup Wizard** that starts automatically if the application is not yet configured.

> [!TIP]
> **System Restore**: If you already have a backup, you can upload it in the very first step of the wizard. Ghost will automatically restore all agents, settings, and even your encrypted API tokens.

### 🛠️ Maintenance & Backup
Ghost features a dedicated **Reset / Maintenance Tab** (**Settings → Reset**) giving you full control over your system:
- **Factory Reset**: Completely wipe the application state and databases with explicit confirmation protection (`CONFIRM_RESET`), silent high-performance reset, and automatic reboot.
- **System Backup**: Create a selective, encrypted ZIP archive of your configuration (`config`, `vault`, `sessions`, `skills`, `design`, `automations`, `memory`, and `ontology` via portable `ontology_backup.json` + `backup_manifest.json`).
- **Restore**: Inspect contained backup sections from `backup_manifest.json` and restore either the full system or individual sections (including live hot-restore for pure ontology archives without restart).
- **Design Systems**: Manage, export, and restore visual themes independently.

### 📚 Further Documentation
- **[Ontology & Knowledge Graph Guide](docs/ONTOLOGY_EN.md)**: T-Box/A-Box schema, 30 default predicates, Interactive Graph Explorer, SFT JSONL dataset export/import, and System-1 Memory-Poisoning protection.
- **[Coding System Guide](docs/CODING_SYSTEM_EN.md)**: Local coding models (Ollama, llama.cpp), ontology routing, `Auto (Ontology)`, lazy MCP servers, verified `apply_patch`, and the Coding & MCP settings tab.
- **[Automations & Scheduled Workflows](docs/AUTOMATIONS_EN.md)**: Dedicated Automations workspace, `+ Create with Prompt` AI wizard, `manage_automations` tool, 6 cron schedule modes, `Auto (Ontology)` routing, and run transcripts.
- **[System-1 Decision Middleware](docs/SYSTEM1_MIDDLEWARE_EN.md)**: Deep dive into the local ModernBERT INT8 ONNX architecture, dataset generation, training in Colab, and sub-15ms pre-flight safety & smart HITL.
- **[Google Workspace Setup](docs/GOOGLE_WORKSPACE_SETUP_EN.md)**: Guide for configuring Gmail, Calendar, and Drive.
- **[Microsoft 365 Setup](docs/MICROSOFT_365_SETUP_EN.md)**: Guide for configuring Outlook and OneDrive via Azure AD.
- **[Payments, Wallet & Binance Setup](docs/PAYMENTS_SETUP_EN.md)**: Guide for configuring credit cards, EVM blockchain wallets, and Binance API trading (including spot and demo accounts).
- **[Skills Development Guide](docs/SKILLS_GUIDE.md)**: Learn about Opt-Out permissions, Progressive Disclosure (`ghost_load_skill`), and packaging custom AI skills.
- **[STT & TTS Setup](docs/STT_TTS_SETUP.md)**: Configure local speech recognition and synthesis.
- **[Multi-Channel Setup](docs/CHANNELS_EN.md)**: Detailed guide for connecting Telegram, Discord, WhatsApp, etc.
- **[RPC API Reference](docs/RPC_API_REFERENCE.md)**: Complete documentation of the JSON-RPC 2.0 WebSocket API (including Automations, Ontology, Kanban, Email, and ACP).
- **[VS Code Extension](docs/VSCODE_EXTENSION_EN.md)**: Official Visual Studio Code extension with sidebar chat, model switching, session controls, and editor actions.
- **[Chrome Extension](docs/CHROME_EXTENSION_EN.md)**: Official Google Chrome extension with Side Panel chat, web context, model switcher, and context-menu actions.
- **[Kanban & Task Orchestration](docs/KANBAN_ORCHESTRATION.md)**: How Multi-Agent Kanban, ontology routing, `/goal`, `/plan`, `/boost`, `/grill-me`, `/swarm`, `/teamwork`, `/agents`, `/browser`, `/review`, `/fix`, `/think`, and `ghost_delegate_task` work.
- **[Google Antigravity & ACP Guide](docs/ANTIGRAVITY_ACP_EN.md)**: Connect Ghost to Google Antigravity CLI (`agy`), Zed, and Antigravity IDE with Guarded Autopilot.
- **[Design System Guidelines](DESIGN.md)**: Specifications and customization guide for the visual theme ("The Monolith").


---

## 🌟 Features

- **Multi-Model Support**: Use Anthropic (Claude), OpenAI (GPT), Google (Gemini), DeepSeek, Mistral, Groq, Together AI, Perplexity, X.AI (Grok), Qwen, Moonshot, MiniMax, NVIDIA, Z.AI, Hugging Face, or Vercel AI Gateway — plus OpenRouter and local runtimes such as **LM Studio**, Ollama, llama.cpp, vLLM, LiteLLM, and IPEX-LLM.
    - **Google Gemini 2.5 & 3**: Comprehensive support for Gemini 1.5, 2.0, 2.5 (`gemini-2.5-flash`), and Gemini 3 models. Features native Multi-Turn Function Calling with cryptographic Thought Signature preservation (`thought_signature`), automated resilience fallback (`skip_thought_signature_validator`), and clean separation of internal reasoning tokens (`reasoningContent`) from visible text.
    - **Multimodal Attachments with Real Capability Detection**: Attach images, audio, video, PDFs, text and code files in chat. Ghost detects what the selected model can actually accept — provider metadata (OpenRouter, Ollama, LM Studio, llama.cpp), a maintained family table, or an explicit user override — and shows the source. Documents are embedded as text so they work with any model; unsupported modalities are explained instead of silently dropped.
    - **Streaming & Reasoning Models**: Real-time SSE streaming with HTTP client pooling (`HttpClientPool`), coalesced chunk buffering (`StreamChunkCoalescer`), envelope stream extraction, multi-turn tool call accumulation, and dedicated support for reasoning models (e.g. DeepSeek Reasoner, OpenAI o1/o3-mini).
    - **Tool-Call History Hygiene**: Automated multi-turn message cleansing across Anthropic, Gemini, and OpenAI providers. Assistant tool calls are strictly paired with succeeding tool response turns, preventing provider validation errors when loading historical sessions from disk.
    - **Local AI Sovereignty**: Complete offline privacy with LM Studio, Ollama, vLLM, and llama.cpp.
- **Coding System (Local CPU Models, Ontology Routing & MCP)**:
    - **Ontology-Routed Endpoints**: `InferenzEndpunkt` nodes for Ollama, llama.cpp, OpenAI-compatible servers and native providers, with context size, schema mode (`native_tools`, `json_schema`, `gbnf`), FIM mode, priority and cost tier.
    - **Task-Aware Routing (`Auto (Ontology)`)**: Picks the best local coding agent from workspace languages, a System-1 intent check and ontology edges; escalates multi-file architecture tasks to the online fallback when no local model qualifies.
    - **Lazy MCP Servers, Plugin Catalog & OAuth 2.1**: stdio and Streamable HTTP servers across ontology nodes, opt-in plugin bundles (`~/.ghost/plugins/*/mcp_config.json`, disabled by default), and authorized skills. Includes progressive discovery (`mcp_list_servers`, `mcp_describe_server`, `mcp_call`), a curated official preset catalog (**Context7**, **Playwright**, **GitHub**, **PostgreSQL**, **Supabase**, **Slack**), vault-key isolation (`forwardVaultEnv: false`, wallet/`mcp_oauth_*` keys blocked), OAuth 2.1 (PKCE S256, RFC 9728/8414/7591, `401` refresh retry), `roots` sandboxing, and HITL/System-1 scoring on every call.
    - **Verified Patching & Coding Tools**: `apply_patch` with atomic `SEARCH/REPLACE` blocks, analyzer/linter verification (`coding.maxVerifyAttempts`), `ghost_coding_route`, `ghost_lookup_docs`, `mcp_list_servers`, `mcp_describe_server`, and `mcp_call`.
    - **Fully Configurable**: Master switch, routing, verification, MCP lifecycle and concurrency limits under **Settings → Toolbox → Coding & MCP**; disabling `coding.enabled` restores the pre-coding behaviour exactly.
- **Multi-Agent Kanban System**: 
    - **Task Orchestration**: Phase 3 task orchestration with automated status transitions.
    - **Dependencies**: Tasks can depend on other tasks (`dependsOnIds`), allowing for complex project workflows.
    - **Automated Execution**: The background `TaskOrchestrator` automatically moves tasks from "Backlog" to "To Do" when prerequisites are met.
    - **Goal-Oriented Execution (`/goal`)**: Messages starting with `/goal` automatically create a Kanban task. The agent enters an autonomous, multi-turn loop to implement the goal, updating status/comments. Tasks are set to `done` on success or `review` with detailed error traces on failure.
    - **Structured Planning Mode (`/plan`)**: Messages starting with `/plan` create a Kanban task and prompt the agent to perform read-only architectural analysis and generate a step-by-step roadmap without modifying the codebase. Once complete, the task is moved to `review` ready for user approval or `/goal` execution.
    - **Multi-Agent Deep Reasoning (`/boost`)**: Launches 3 parallel read-only specialist perspectives (Architecture, Security/Risks, Verification) with deep Knowledge Graph traversal (`maxDepth: 4`) and synthesizes a unified conclusion (`⚡` Kanban task).
    - **Interactive Requirements Interview (`/grill-me`)**: Sticky read-only interview mode that inspects the codebase first and asks concise design questions with concrete answer options (`(Recommended)`) before work begins.
    - **Swarm Board (`/swarm` & `/swarm board`, Fullscreen `Alt + S`)**: Launches a coordinator, parallel specialized workers, and a dedicated read-only verifier on a shared live Message Board (`SwarmBoardScreen`) with direct user steering and `Alt + S` fullscreen toggle.
    - **Collaborative Team Projects (`/teamwork`)**: Orchestrates large multi-phase projects locally via an ontology-routed Kanban pipeline (`🤝` tasks linked via `dependsOnIds`).
    - **Agent Manager (`/agents`) & Browser Subagent (`/browser`)**: `/agents` opens the Agent Manager including live subagent tracking (`ActiveSubagentsTab` via `ActiveRunTracker`); `/browser` delegates web research, UI testing, DOM/console inspection, and screenshots to an isolated `browser_*` subagent.
    - **Slash-Command Autocomplete**: Typing `/` in the chat input opens an interactive command picker with badges, descriptions, and instant execution for `/agents` and `/swarm board`.
    - **Read-Only Code & Architecture Audit (`/review`)**: Messages starting with `/review` inject a pre-turn `git status` / `git diff` snapshot and run a strictly read-only audit against `GEMINI.md` rules (layer decoupling, ObjectBox stub, System-1/HITL, DE/EN localization, Monolith tokens), outputting structured `Blocker`, `Warnings`, and `Tips` without creating Kanban tasks or modifying files.
    - **Focused Bugfix & Verification (`/fix`)**: Messages starting with `/fix` create a `🔧` Kanban task, route via ontology with `coding` bias, diagnose the root cause of errors, stacktraces, or `/review` findings, apply a fix, and verify via `dart analyze` / tests without pausing for an upfront plan.
    - **Deep Reasoning & Trade-Offs (`/think`)**: Messages starting with `/think` trigger strictly read-only, multi-step architectural reasoning enriched with deep Knowledge Graph traversal (`maxDepth: 4`) to evaluate options, risks, edge cases, and a clear recommendation without writing code or Kanban tasks.
    - **Ontology-Driven Multi-Agent Routing & Delegation**:
        - **Automatic Competency Derivation (`HAT_KOMPETENZ`)**: Automatically derives agent domain competencies in the Knowledge Graph by combining explicit `competencies` tags, prompt/profile keyword analysis (`AgentDomainTaxonomy`), and allowed skill domains (`DARF_NUTZEN` → `GEHOERT_ZU_DOMAIN`).
        - **Intelligent Slash-Command & Kanban Routing**: `TaskOrchestrator` evaluates all enabled agents across competency match, skill match, name match, and current workload penalty to automatically assign `/goal`, `/plan`, `/fix`, `/review`, `/think`, and `Auto (Ontologie)` Kanban tasks to the best-suited specialist.
        - **Dynamic Sub-Task Delegation (`ghost_delegate_task`)**: Agents can delegate specialized sub-tasks to the top-scoring specialist via the ontology graph, complete with `dry_run` routing previews and recursion depth protection (`maxDelegationDepth`).
- **Native ObjectBox Ontology & Knowledge Graph Memory**: Structured symbolic memory alongside vector RAG and standard key-value storage.
    - **T-Box & A-Box Rules**: Local ObjectBox graph (`OntologyRelationDef`, `OntologyNode`, `OntologyEdge`) with functional predicates (e.g., `WOHNT_IN`, `HEISST`, `ARBEITET_BEI` automatically replacing prior values) and transitive predicates (e.g., `LIEGT_IN`, `TEIL_VON`, `BENOETIGT_SKILL`) for multi-hop reasoning.
    - **Automatic Fact Extraction with System-1 Memory-Poisoning Protection**: Pre-turn graph context injection (`[KNOWLEDGE GRAPH]`) and async post-turn LLM fact extraction (`OntologyExtractor`), strictly gated behind System-1 security checks (`system1Middleware`, injection/HITL flags) and skipped for internal runs (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_`) and read-only slash modes (`/review`, `/think`, `/grill-me`, `/boost`) so malicious or untrusted prompts cannot poison long-term memory.
    - **Graph Tools**: Agents can directly assert and traverse structured facts via `ghost_ontology_assert` and `ghost_ontology_query`.
    - **Interactive Graph View, Multi-Hop Inspector & SFT Dataset Export/Import**: Dedicated Settings UI (**Settings → Toolbox → Memory → Ontology**) to switch between List and **Interactive Force-Directed Graph View** (`OntologyGraphView` with pan/zoom, dragging, detail inspector, and fullscreen mode), filter facts and entities (`All`, `Personal`, `Governance`, `Rules`), view personal vs. governance edge counts (`personalEdges` / `governanceEdges`), test 1–4 hop graph traversals with prompt previews, add facts manually, export/import Unsloth & HuggingFace JSONL SFT training datasets (with **Public PII-Anonymized** and **Private** presets), clear learned personal facts while keeping system/skill governance links active, and import/export JSON backups (`ontology` backup section with zero-restart hot-restore).
- **Memory Engine (RAG & Standard)**: Expand your agent's knowledge through local vector and keyword storage.
    - **Standard Memory**: Keyword-based, encrypted local memory (Hive). Information is stored securely and retrieved via exact matches.
    - **RAG Memory (ObjectBox)**: Retrieval-Augmented Generation with semantic vector search, powered by a high-performance local ObjectBox database.
    - **Project-Isolated Workspace RAG**: Automatically index files in a folder named `rag` within each active workspace directory. Plain text files (`.txt`, `.md`, `.json` etc.) and PDFs are parsed and scoped by canonical `workspacePath` so switching projects never wipes or cross-contaminates another project's RAG index.
    - **Shortest Job First (SJF) Indexing**: Scanned files to index are sorted by size. Small files are indexed immediately, guaranteeing instant availability of lightweight documents while large files process in the background.
    - **Local Privacy Enforcement**: Workspace RAG is restricted to local embedding providers (e.g. Ollama, LM Studio) to ensure entire local documents are never sent to third-party cloud APIs.
    - **Automatic Embeddings**: If an OpenRouter API key is available, RAG Memory defaults to the free `nvidia/llama-nemotron-embed-vl-1b-v2:free` model.
    - **Long-term Memory**: The agent can save important facts and find them later using semantic search.
- **Google Workspace Integration**:
    - **Gmail**: Read, search, **delete** (trash), and **send new emails**.
    - **Calendar**: List appointments, **add new events**, and **delete events**.
    - **Google Drive**: Search, list, and **delete** files.
- **Microsoft 365 / Outlook Integration**:
    - **Outlook Mail**: Read, search, and **send emails** via Microsoft Graph.
    - **Outlook Calendar**: List appointments and **add new events**.
    - **OneDrive**: Search and list files in your cloud storage.
- **Google Antigravity & ACP (Agent Client Protocol)**:
    - **Standalone ACP Server (`bin/ghost_acp.dart` / `ghost_acp` Binary)**: Headless STDIO and multi-client WebSocket JSON-RPC 2.0 server with shared `~/.ghost/ghost.json` state (or `--isolated` / `--state-dir`), full multi-provider vault/environment key fallback, per-turn workspace scoping, Automations/Swarm/Slash-mode parity (`/swarm`, `/boost`, `/teamwork`, `/browser`, `/plan`, `/fix`, `/review`, `/think`, `/grill-me`), and `HAT_KOMPETENZ` ontology routing.
    - **Guarded Autopilot**: Antigravity-style confirmation gating (`reviewMode` vs. `autoAccept`) for file modifications and terminal command execution.
    - **Workspace RAG Context Provider**: Project-isolated ObjectBox vector search & Ontology facts exposed as an ACP context provider (`ghost.workspace_rag`) to feed relevant codebase context directly into prompts.
    - **Kanban-to-Task Bridge**: Seamlessly translates Antigravity multi-step plans into linked Ghost Kanban task pipelines with bidirectional progress synchronization.
    - **Registered Tools**: Exposes Ghost skills (`ghost_apply_patch`, `ghost_workspace_rag`, `ghost_kanban_pipeline`, `ghost_vault_keys`, `ghost_exec`, `ghost_web_search`) as native Antigravity tools.
- **Visual Studio Code & Google Antigravity IDE Integration**:
    - **Secondary Sidebar**: Embedded as a native tab in the Auxiliary Bar alongside Antigravity and Chat.
    - **Antigravity IDE Compatibility**: Fully compatible with the Google Antigravity IDE (VS Code fork) and standard VS Code.
    - **Guarded Autopilot Integration**: Review-mode dialogs with integrated diff view and confirmation gating before patches are applied.
    - **Dynamic Workspace Sync**: Real-time workspace file saving and state synchronization with Ghost's internal state.
    - **Editor Actions**: Right-click context menu (`👻 Ghost AI`) for code explanation, refactoring, unit test generation, and diagnostics error fixing.
    - **Real-Time Streaming**: Live token streaming (`agent.stream`) and tool execution activities (`agent.activity`).
- **Email Integration**:
    - **IMAP/SMTP Support**: Configure multiple standard email accounts directly in settings (using secure storage for credentials).
    - **Background Syncing**: The background `EmailPoller` automatically syncs mailboxes and stores cached emails locally.
    - **AI Processing**: Automated AI email analysis including priority classification, urgency checks, spam filtering, calendar detection, and generation of reply drafts based on the user's preferred writing style.
    - **Attachments**: List and download email attachments directly to your workspace.
- **Extensible Skills & Progressive Loading (Opt-Out)**:
    - **Opt-Out Skill Access (`disabledSkills`)**: Every agent (default and custom) receives access to all installed skills by default and can selectively opt out via `disabledSkills` (synchronized as `DARF_NUTZEN` permission edges in the Ontology Graph).
    - **Token-Efficient Progressive Disclosure (`ghost_load_skill`)**: Only a compact `[AVAILABLE SKILLS]` index is injected into the system prompt; agents load full `SKILL.md` instructions, `.venv`/Node/MCP runtime metadata, `BENOETIGT_SKILL` dependencies, and `ERFORDERT_HITL` security policies on demand via `ghost_load_skill`.
    - **Modular System**: Load and manage skills to extend agent capabilities.
    - **Agent-specific Skills**: Enable or disable features for specific agent profiles.
    - **UI-based Creation**: Create new skills directly in the app using pre-defined templates (Python/Node.js).
    - **Polyglot Runtimes**: Automatic management of **Python (venv)** and **Node.js (node_modules)** environments for skills.
    - **MCP Server Support**: Direct integration of Model Context Protocol servers as Ghost skills.
- **Design Systems**:
    - **Centralized Management**: Manage multiple visual themes in a dedicated settings hub.
    - **Markdown-based Styling**: Create and edit design systems using a simple, structured Markdown format (`DESIGN.md`).
    - **Backup & Restore**: Securely back up your design systems and restore them to any Ghost instance.
    - **Unified Branding**: Apply a consistent look and feel across all agents with standardized design tokens based on "The Monolith" aesthetic.
- **Advanced Tools**:
    - **Interactive Shell**: Execute shell scripts and Python code directly by the agent.
    - **Web Search & Headless Browser (`BrowserTool`)**: Integrated web search via DuckDuckGo plus Puppeteer browser automation (`goto`, `waitForSelector`, `click`, `type`, `getText`, `evaluate`, `inspectDom`, `getConsoleLogs`, `getPageInfo`, `screenshot`).
    - **File System & Symlink-Hardened Sandbox**: Full access to read, write, and manage local files strictly scoped to the active workspace or project root, resolving symlinks via `resolveSymbolicLinksSync()` and failing closed on broken symlinks or outside escapes.
    - **Chat Search (Ctrl+F)**: Fast in-session search with real-time highlighting and interactive navigation between matches.
    - **GitHub**: Integration for managing repositories and issues.
- **Multi-Channel Messenger Support**:
    - **13 Channels**: Connect your agent to Telegram, Discord, WhatsApp (Meta), Slack, Signal, iMessage (BlueBubbles), MS Teams, Google Chat, Matrix, Nextcloud Talk, Tlon/Urbit, Zalo, and WebChat.
    - **Smart Sorting & Searching**: Easily manage your communication channels with integrated search filters and automated grouping by status.
    - **Resilient Connections**: Improved stability for messaging gateways (like Telegram), featuring automatic connection recovery and automated token/credential cleanup.
    - **DM Policies**: Granular control over who can message your bot (Pairing, Allowlist, Open, Disabled).
    - **Voice Messages & Local Dictation**: Supports receiving/sending voice messages and provides **high-performance local offline dictation** (Whisper `base` via Sherpa-ONNX) directly in the app.
- **Automations & Scheduled Workflows**:
    - **Dedicated Automations Workspace**: Accessible directly from the sidebar (`Automations`), offering real-time search, active/paused toggles, status badges, and one-click manual triggers (`Run Now`).
    - **`+ Create with Prompt` AI Wizard**: Describe a recurring workflow in plain language and let Ghost draft the title, exact non-rounded schedule, step-by-step instructions, and Ontology specialist match automatically.
    - **Human-Readable Schedule Picker**: Configure **Daily**, **Weekdays** (multi-time), **Weekly**, **Hourly**, **Interval** (1–59 min / 1–24 h), or **Custom Cron** schedules with live validation and next-3-runs prediction.
    - **Ontology Routing & Model Overrides**: Assign automations to **`Auto (Ontology)`** for dynamic specialist selection per run (or pin a specific agent plus provider/model overrides).
    - **Persistent Run History & Full Transcripts**: Inspect every run's status, duration, resolved agent/model, and summary—and click any run to view its complete `auto_*` chat transcript (kept separate from the main chat sidebar) with full ZIP backup support (`automations` section).
    - **Agent Tool (`manage_automations`) & Safe Fallback**: Agents can list, create, update, pause/resume, delete, and run automations directly from chat (`ManageAutomationsTool`); custom-agent `cronSchedule` definitions automatically bridge into `AutomationManager`, and deleting a custom agent safely reassigns its automations to `Auto (Ontology)`.
- **Privacy & Security**:
    - **System-1 Decision Middleware**: Ultra-fast non-autoregressive local Cross-Encoder engine (`ModernBERT INT8 ONNX`) operating in sub-15ms on CPU. Features pre-flight prompt injection / jailbreak blocking, phishing & crypto-drainer screening, dynamic tool payload risk scoring (evaluating full shell commands, financial amounts, and contracts), and smart Human-In-The-Loop (HITL) semantic intent verification (distinguishing explicit approval from refusal).
    - **Human-In-The-Loop (HITL) & Session-Scoped Skill Approvals**: Sensitive actions (file system, terminal, web access) require explicit user confirmation via interactive **YES / NO buttons** in the chat. Eligible non-critical skills (`SkillHitlMatcher`) bind narrow execution signatures (`skillDir`, read-only `httpCli`, or read-only `browserHost`) to the active chat session after confirmation—displaying a revocable badge in the chat header (`agent.revokeSessionSkillApproval`)—while always keeping `ERFORDERT_HITL`, `high`/`critical`, `finance`/`security`, financial/payment/trading, and mutating tools protected.
    - **Security Audit Logs**: Track and review all security-relevant actions and events directly in the UI.
    - **Prompt Hardening**: Advanced system prompts protect the agent from jailbreaks and instructions that attempt to bypass security rules.
    - **Network Restriction & Action Limits**: Complete isolation of outbound web tools and remote coding escalation when high security is enabled, plus a configurable per-turn action limit (`maxIterations`) and confirmation prompts when disabling HITL/System-1 on sensitive skills.
    - **Secure Vault**: API keys, agent configurations, and memory settings are encrypted with AES-256-GCM and stored only on your machine.
    - **AI Provider Search & Masking**: Sensitive API keys are masked by default and can be easily managed with a dedicated search filter.
- **Autonomous Billing & Payments**:
    - **Payment Execution**: Agents can perform online transactions on behalf of the user using the `execute_payment` tool if credit card credentials are configured in the secure vault.
    - **Budget Control**: Limits are configured via `BillingConfig`. Agents cannot exceed the balance, and users are notified to top up if transactions fail due to insufficient funds.
    - **HITL Integration**: Payments require explicit confirmation unless autonomous billing is explicitly enabled.
    - **Credit Card Transactions**: Persistent local tracking of credit card transaction history (SUCCESS/FAILED) with scrolling UI and automatic user notifications.
    - **Web3 & Crypto Integration**: Connecting decentralized crypto wallets via **Reown AppKit** (formerly WalletConnect) to view ERC-20 token balances and perform crypto top-ups directly in the app.
    - **Agent EVM Wallet (Autonomous Blockchain Payments)**: Configure a private key in the secure vault (`agent_wallet_private_key`) to allow the agent to run autonomous native/ERC-20 token payments (`execute_blockchain_payment`) and token swaps (`execute_token_swap`) on chains like BSC, Polygon, and Ethereum.
    - **Binance & Demo Trading**: Integrate Binance Spot and Demo Trading APIs (`binance_get_balances`, `binance_get_ticker`, `binance_create_order`, `binance_demo_get_balances`, `binance_demo_create_order`) allowing agents to query spot/demo balances, check tickers, and place live/simulated orders.
- **Token Usage Tracking**: Monitor input and output tokens for every session to keep track of AI usage and costs.
    - **Real-time Monitoring**: Accurate token counting parsed directly from model response metadata.
    - **Cumulative Usage**: Integrated Usage Provider to track total consumption across sessions and restarts.
    - **Encrypted Database**: Chat sessions and avatars are stored in a local Hive database with additional encryption.
    - **Avatar Management**: Images are stored directly in the database for maximum privacy.
    - **Self-hosted**: Full control over your data and codebase.
- **Modern User Interface & Session Management**:
    - **"The Monolith" Design**: A minimalist, high-contrast interface inspired by "Ghost Minimalist Noir" for a distraction-free experience.
    - **Smart Auto-Titling & Copy UX**: Automatic 4–6 word session title generation (`SessionTitleGenerator`) with manual rename protection (`isTitleManual`), plus seamless multi-line message text selection and 1-click copy buttons.
    - **Folder Organization & Batch Deletion**: Group chats into folders and batch-delete entire session trees permanently from disk, guaranteeing complete transcript cleanup without reappearance.
    - **Smart Autoscroll**: Intelligent viewport tracking that respects your reading position during history inspection and automatically scrolls only on new prompts or active bottom streaming.
    - **Chat, Kanban, Swarm Board, Automations & Email Navigation**: Quick access to conversations, Kanban tasks, the 4-tab Swarm Board v2 (**Overview**, **Board** with channels & steering, **Members**, **Hive** `@mention` graph, `Alt + S` fullscreen), scheduled Automations (incl. `/automation` command), and Email directly from the sidebar or clickable `ghost://open/...` links in chat.
    - **Built-in Skills (16), Plugin Bundles, Lifecycle Hooks & Rules**: 16 embedded built-in skills (`user > plugin > builtin`, including `ghost-guide`, `ghost-automation`, `ghost-swarm`, `ghost-plugin`, `ghost-generative-ui`, `ghost-mcp-apps`), toggleable plugin bundles (`~/.ghost/plugins/`), `runInShell: false` lifecycle hooks (`hooks.json` with workspace trust gate after System-1/HITL), and auto-loading of `GEMINI.md`/`AGENTS.md` (explicit project workspaces only) plus plugin `rules/*.md` (48 KB/file, 96 KB total budget).
    - **Session Tools, Generative UI & MCP Apps**: Expanded session tools (`session_search`, `session_create`, `session_rename`, HITL-protected `session_delete`), CSP-sandboxed HTML/SVG widgets (`ghost_render_widget`, 64 KB cap), and MCP `ui://` resources (`ghost_mcp_list_resources`, `ghost_mcp_read_resource`).
    - **Code / Projects Multi-Workspace Manager**: Collapsible sidebar section below *Automations* to add existing local project folders, create new projects (with optional `git init`), view live Git branches, switch the active workspace with an interactive chat header badge, filter chats per project, and safely remove entries from Ghost without deleting local files.
    - **Code Rendering**: Highlights and formats code blocks for easy reading.
    - **Settings Hub**: Centrally manage all configurations across dedicated tabs for **Profile**, **Agent Profiles** (`Main Agent`, `Custom Agents`), **API Management**, **Integrations**, **Channels**, **Payments**, **Toolbox** (`Skills`, `Design Systems`, `Memory` & Ontology, `Browser`, `Filesystem`, `Coding & MCP`, `Plugins`), **Security**, **Gateway**, and **Reset**.
- **System Stability & Maintenance**:
    - **Gateway Status & Live Logs**: Real-time monitoring of gateway performance, connected clients, and system logs directly in the app.
    - **Secure Shutdown**: Robust background shutdown process ensuring all databases are properly closed before the system exits or resets.
    - **Backups with Token Persistence**: Your API tokens are securely included in backups and automatically restored to the vault.


---

## 📜 License

Released under the permissive [MIT License](LICENSE), giving you full freedom to modify the code and distribute it without restrictions.
