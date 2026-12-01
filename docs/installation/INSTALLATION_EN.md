# Ghost Installation Guide (English)

This guide provides detailed instructions on how to set up, build, and configure Ghost from source.

---

## 🚀 Quick Start

### 1. Clone & Install Dependencies
Clone the repository and install Flutter/Dart dependencies:
```bash
git clone https://github.com/Tirggel/ghost.git
cd ghost
flutter pub get
```

### 2. Prerequisites
- **Dart SDK `^3.14.0` & Flutter SDK `3.50.1`** ([Flutter Install](https://docs.flutter.dev/get-started/install)). Flutter 3.50.1 bundles Dart 3.14.0; older Flutter releases are rejected by `pubspec.yaml`.
- **Python 3.10–3.13** (Required for System-1 Decision Middleware and channel STT/TTS scripts; no `onnxruntime` wheels exist for Python 3.14+):
  ```bash
  pip install -r docs/installation/requirements.txt
  ```
- **ObjectBox Native Library (`6.0.0-rc`)**: Required for RAG Memory and the Native Ontology Knowledge Graph. It must match the Dart packages `objectbox` / `objectbox_flutter_libs` 6.0.0-rc.1.
  - **Linux:** `bash docs/installation/scripts/install_linux.sh`
  - **macOS:** `bash docs/installation/scripts/install_mac.sh`
  - **Windows:** `powershell -ExecutionPolicy Bypass -File docs/installation/scripts/install.ps1`
- **Desktop build toolchains** (only needed when building from source):
  - **Linux:** Clang, CMake, Ninja, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `libstdc++-12-dev`, `libsecret-1-dev`, `libjsoncpp-dev`, `libasound2-dev`
  - **macOS:** Xcode with the macOS 11.0+ SDK
  - **Windows:** Visual Studio 2022 with the Desktop development with C++ workload

> [!IMPORTANT]
> Upgrading from `v0.4.0` moves Ghost from ObjectBox 5.x to 6.0.0-rc. Create a **system backup** under **Settings → Reset → Backup** before upgrading. The ObjectBox data model itself (`modelVersion` 5) is unchanged.

### 3. Run Ghost
The easiest way to run Ghost is to start the integrated application. The **Integrated Engine** (gateway, agent loop, ObjectBox stores, Kanban orchestrator, and Automations scheduler) starts automatically within the app:
```bash
flutter run
```
On first launch, the interactive **Setup Wizard** guides you through configuration. If you already have a backup ZIP, you can upload it on step 1 via **Restore**.

### 4. External Integrations (Optional)
- **Google Workspace (Gmail, Calendar, Drive)**: Configure OAuth clients in Google Cloud Console following **[Google Workspace Setup (English)](../GOOGLE_WORKSPACE_SETUP_EN.md)**, then enter your Client IDs and Client Secret under **Settings → Integrations**.
- **Microsoft 365 (Outlook Mail, Calendar, OneDrive)**: Configure an Entra ID app registration following **[Microsoft 365 Setup (English)](../MICROSOFT_365_SETUP_EN.md)**.

---

## 🧠 Memory, RAG & Ontology Setup

Ghost uses **ObjectBox (`6.0.0-rc`)** locally for both semantic RAG (`objectbox_rag`) and the structured Ontology Knowledge Graph (`objectbox_ontology`). The Flutter plugins download the matching native library automatically during `flutter build`.

1. **Native Libraries**: Ensure the ObjectBox C library is installed for your OS (see Step 2 above).
2. **RAG & Local Embedding Requirement**: Under **Settings → Toolbox → Memory**, select an embedding provider/model and click Test & Enable. To protect local privacy, **Workspace RAG** (automatically indexing `.txt`, `.md`, `.json`, and `.pdf` files placed inside `<workspace>/rag/`, isolated per registered project `workspacePath`) requires a local embedding provider such as **Ollama** or **LM Studio**.
3. **Ontology & Knowledge Graph**: Enabled by default under **Settings → Toolbox → Memory → Ontology**. Includes T-Box/A-Box persistence, multi-hop inference, and System-1-gated post-turn fact extraction (see **[Ontology & Knowledge Graph Guide](../ONTOLOGY_EN.md)**).

---

## 🧑‍💻 Local Coding Models (Optional)

The coding subsystem is enabled by default but stays dormant until a local endpoint answers. The seeded defaults target Ollama:

```bash
ollama serve
ollama pull qwen2.5-coder:1.5b-base
ollama pull qwen2.5-coder:3b
```

For llama.cpp, start `llama-server --host 127.0.0.1 --port 8080 --ctx-size 16384` and configure an endpoint with provider type `llama_cpp` and base URL `http://localhost:8080/v1`.

Open **Settings → Toolbox → Coding & MCP** to verify endpoints, edit models/context/schema mode, manage lazy MCP servers, and set verification limits. Disable the whole subsystem there if you only use online providers. See the **[Coding System Guide](../CODING_SYSTEM_EN.md)** for routing, MCP security, patch verification, and all RPC methods.

---

## 🛡️ System-1 Decision Middleware Setup (Optional)

Ghost includes a local non-autoregressive decision middleware powered by ModernBERT INT8 ONNX. Use **Python 3.10–3.13** (no `onnxruntime` wheels for 3.14+):
1. **Python Dependencies**:
   ```bash
   python3.11 -m venv scripts/.venv        # or: uv venv --python 3.11 scripts/.venv
   scripts/.venv/bin/python -m pip install -r docs/installation/requirements.txt
   ```
   `System1Service.resolvePythonExecutable()` prefers `scripts/.venv/bin/python`, so a virtualenv is all it takes to enable System-1.
2. **Model File**: Ensure `ghost_system1_int8.onnx` is placed at `scripts/models/ghost_system1_int8.onnx`.
3. **Activation**: Open **Settings → Security** and toggle **System-1 Decision Middleware**.

---

## 🤖 Running the Headless ACP CLI (`bin/ghost_acp.dart`)

Ghost can also run headlessly (without Flutter UI) as an **Agent Client Protocol (ACP)** server for Google Antigravity CLI (`agy`), Zed, or Dev Containers. By default it shares `~/.ghost/ghost.json` with the desktop app (or pass `--isolated` / `--state-dir` for project-local state):
```bash
# STDIO mode (shared ~/.ghost state)
dart bin/ghost_acp.dart --workspace /path/to/project

# Isolated project-local state (<workspace>/.ghost)
dart bin/ghost_acp.dart --workspace /path/to/project --isolated

# WebSocket mode
dart bin/ghost_acp.dart --ws --port 3001 --workspace /path/to/project
```
Release builds also compile the standalone `ghost_acp` (`ghost_acp.exe` on Windows) CLI binary directly into `ghost-releases/<platform>/`. See **[Google Antigravity & ACP Guide](../ANTIGRAVITY_ACP_EN.md)** for full configuration and multi-provider environment variable details.

---

## 📦 Building Desktop Releases (Linux, Windows, macOS)

### Local Release Build
To compile a standalone release bundle for your current OS (including bundled native libraries and runtime scripts in `ghost-releases/`):
- **Linux & macOS** *(macOS requires deployment target `11.0+`)*:
  ```bash
  ./scripts/build_release.sh
  ```
- **Windows (PowerShell)**:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\build_release.ps1
  ```

### Multi-Platform CI/CD via GitHub Actions
Because Flutter Desktop requires native platform toolchains (MSVC on Windows, Xcode on macOS, Clang/GTK3 on Linux), Ghost includes an automated workflow in [`.github/workflows/build-releases.yml`](../../.github/workflows/build-releases.yml):
- **Automatic Release on Tag**: Pushing a version tag (`git tag v0.5.0 && git push origin v0.5.0`) compiles **Linux (`x64`)**, **Windows (`x64`)**, and **macOS (`Universal`)** in parallel and publishes `ghost-linux-x64.tar.gz`, `ghost-windows-x64.zip`, and `ghost-macos-universal.zip` to **GitHub Releases**.
- **Manual Trigger**: Run the workflow anytime under the **Actions** tab on GitHub via **Run workflow**.

---

## 🛠️ Developer Notes & Troubleshooting

### 1. Code Generation (`build_runner`) & Headless ObjectBox Rule
Whenever you modify ObjectBox `@Entity()` classes or `@JsonSerializable()` models, regenerate code with:
```bash
dart run build_runner build --delete-conflicting-outputs
```
> [!IMPORTANT]
> `objectbox_generator` overwrites `lib/objectbox.g.dart` with an unconditional `objectbox_flutter_libs` import, which pulls in `dart:ui` and breaks `bin/ghost_acp.dart`. Always restore the conditional import via `lib/engine/infra/objectbox_flutter_libs_stub.dart` immediately after running `build_runner`.

### 2. Clean Project & Update Dependencies
```bash
flutter clean
flutter pub get
```

### 3. Maintenance, Backup & Reset
Open **Settings → Reset** inside the Ghost app to create selective encrypted ZIP backups (`config`, `vault`, `sessions`, `skills`, `design`, `automations`, `memory`, `ontology`), inspect/restore archives (with zero-restart hot-restore for pure `ontology` backups), inspect live Gateway logs, or perform a Factory Reset.

---

## 📚 Specialized Guides
- **[Coding System Guide](../CODING_SYSTEM_EN.md)**: Local coding models, ontology routing, MCP servers, verified patches, and the Coding & MCP settings tab.
- **[Ontology & Knowledge Graph Guide](../ONTOLOGY_EN.md)**: T-Box/A-Box architecture, Interactive Graph Explorer, SFT JSONL export/import, and Memory-Poisoning protection.
- **[Automations & Scheduled Workflows](../AUTOMATIONS_EN.md)**: Human-friendly cron schedules, `+ Create with Prompt`, `manage_automations` tool, and run transcripts.
- **[Kanban & Task Orchestration](../KANBAN_ORCHESTRATION.md)**: Multi-agent workflows, ontology routing, `/goal`, `/plan`, `/boost`, `/grill-me`, `/swarm`, `/teamwork`, `/review`, `/fix`, `/think`, `/browser`, `/agents`, and `ghost_delegate_task`.
- **[System-1 Decision Middleware](../SYSTEM1_MIDDLEWARE_EN.md)**: Local ModernBERT INT8 ONNX engine, risk scoring, and smart HITL.
- **[Skills Development Guide](../SKILLS_GUIDE.md)**: Opt-out permissions, Progressive Disclosure (`ghost_load_skill`), and custom skills.
- **[Google Antigravity & ACP Guide](../ANTIGRAVITY_ACP_EN.md)**: STDIO/WebSocket ACP server and Guarded Autopilot.
- **[VS Code Extension](../VSCODE_EXTENSION_EN.md)** & **[Chrome Extension](../CHROME_EXTENSION_EN.md)**
- **[Multi-Channel Setup](../CHANNELS_EN.md)** & **[STT & TTS Setup](../STT_TTS_SETUP.md)**
- **[Payments, Wallet & Binance Setup](../PAYMENTS_SETUP_EN.md)**
- **[RPC API Reference](../RPC_API_REFERENCE.md)**
