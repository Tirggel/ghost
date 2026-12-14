# Ghost Installations- & Setup-Anleitung (Deutsch)

Diese Anleitung beschreibt sowohl die **Ein-Klick-Einrichtung fertiger GitHub-Releases** als auch das **Bauen aus dem Quellcode** unter Windows, Linux und macOS.

---

## ⚡ Schnellinstallation (Fertige GitHub-Releases)

Lade das passende Archiv für dein Betriebssystem von **[GitHub Releases](https://github.com/Tirggel/ghost/releases)** herunter (`ghost-windows-x64.zip`, `ghost-linux-x64.tar.gz` oder `ghost-macos-universal.zip`), entpacke es und führe das enthaltene Install-Skript im entpackten Ordner aus:

- **Windows:**
  Doppelklick auf `install.bat` oder in PowerShell:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\install.ps1 -Start
  ```
- **Linux:**
  ```bash
  chmod +x install.sh
  ./install.sh --start
  ```
- **macOS:**
  ```bash
  chmod +x install.sh
  ./install.sh --start
  ```

### Was das Install-Skript automatisch einrichtet
1. **System-Runtimes & DLLs:**
   - **Windows:** Prüft und installiert die **Microsoft Visual C++ 2015–2022 Redistributable (x64)** (`vcruntime140.dll`, `vcruntime140_1.dll`, `msvcp140.dll` — erforderlich für Flutter, ObjectBox, Sherpa-ONNX und ONNX Runtime) sowie **FFmpeg**.
   - **Linux:** Installiert benötigte GTK3-, `libsecret`-, `jsoncpp`-, ALSA-, `zenity`-, `ffmpeg`-, `curl`- und Python-`venv`-Pakete über `apt`, `dnf`, `pacman` oder `zypper`.
   - **macOS:** Entfernt das Gatekeeper-Quarantäne-Attribut (`com.apple.quarantine`) von `Ghost.app` / `ghost_acp` und installiert `ffmpeg` + Python 3.11 über Homebrew (oder `uv`, falls Homebrew fehlt).
2. **ObjectBox Native Library (`6.0.0-rc`):** Prüft bzw. lädt `objectbox.dll` / `libobjectbox.so` / `libobjectbox.dylib` in das passende Laufzeitverzeichnis.
3. **Python 3.10–3.13 Umgebung (`scripts/.venv`):** Findet oder installiert ein kompatibles Python (`3.10–3.13`, da `onnxruntime` keine Wheels für `3.14+` anbietet), legt `scripts/.venv` an und installiert alle Pakete aus `scripts/requirements.txt` (`onnxruntime`, `transformers`, `numpy`, `faster-whisper`, `piper-tts`, `pathvalidate`, `gdown`).
4. **System-1 & Sprachmodelle (`scripts/models/`):** Lädt `ghost_system1_int8.onnx` (und weitere Modelle) aus dem [Google-Drive-Ordner](https://drive.google.com/drive/folders/1DcD1mZ6AsOcS8GClzL-eivzxu09XyECi?usp=sharing) nach `scripts/models/` herunter und cached den ModernBERT-Tokenizer vor. (Über `GHOST_SYSTEM1_MODEL_URL` lässt sich optional eine direkte URL vorgeben; `--skip-system1` / `-SkipSystem1` überspringt den Download.)

Anschließend einfach `ghost.exe` (Windows), `./ghost` (Linux) bzw. `Ghost.app` (macOS) starten. Beim ersten Start führt dich der interaktive **Einrichtungsassistent** durch das Setup (oder stellt direkt ein vorhandenes Backup-ZIP wieder her).

---

## 🛠️ Entwickler-Setup (Build aus dem Quellcode)

### 1. Repository klonen & automatischen Installer ausführen
Klone das Repository und starte dasselbe Install-Skript aus dem Repo-Root — es erkennt `pubspec.yaml` und richtet auch Build-Abhängigkeiten (unter Linux), ObjectBox (`6.0.0-rc`), `scripts/.venv` und das System-1-Modell ein:
```bash
git clone https://github.com/Tirggel/ghost.git
cd ghost
flutter pub get
```
- **Linux:** `bash docs/installation/scripts/install.sh` (oder `install_linux.sh`)
- **macOS:** `bash docs/installation/scripts/install.sh` (oder `install_mac.sh`)
- **Windows:** `powershell -ExecutionPolicy Bypass -File docs\installation\scripts\install.ps1`

### 2. Manuelle Voraussetzungen (Referenz)
- **Dart SDK `^3.14.0` & Flutter SDK `3.50.1`** ([Flutter Installation](https://docs.flutter.dev/get-started/install)). Flutter 3.50.1 enthält Dart 3.14.0; ältere Flutter-Releases werden von `pubspec.yaml` abgelehnt.
- **Python 3.10–3.13** (Erforderlich für System-1 Entscheidungs-Middleware und Kanal-STT/TTS-Skripte; für Python 3.14+ existieren keine `onnxruntime`-Wheels):
  ```bash
  python3.11 -m venv scripts/.venv
  scripts/.venv/bin/python -m pip install -r docs/installation/requirements.txt
  ```
- **ObjectBox Native Library (`6.0.0-rc`)**: Erforderlich für RAG Memory und den nativen Ontologie Knowledge Graph. Muss zu den Dart-Paketen `objectbox` / `objectbox_flutter_libs` 6.0.0-rc.1 passen.
- **Desktop-Build-Toolchains** (nur für Builds aus dem Quellcode):
  - **Linux:** Clang, CMake, Ninja, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `libstdc++-12-dev`, `libsecret-1-dev`, `libjsoncpp-dev`, `libasound2-dev`
  - **macOS:** Xcode mit macOS-11.0+-SDK
  - **Windows:** Visual Studio 2022 mit Workload „Desktopentwicklung mit C++“ (sowie Visual C++ 2015–2022 Redistributable x64 auf Zielsystemen)

> [!IMPORTANT]
> Das Upgrade von `v0.4.0` hebt Ghost von ObjectBox 5.x auf 6.0.0-rc. Erstelle vor dem Upgrade ein **System-Backup** unter **Einstellungen → Zurücksetzen → Backup**. Das ObjectBox-Datenmodell selbst (`modelVersion` 5) bleibt unverändert.

### 3. Ghost starten
Der einfachste Start aus dem Quellcode erfolgt über die integrierte Anwendung. Die **integrierte Engine** (Gateway, Agent-Loop, ObjectBox-Stores, Kanban-Orchestrator und Automations-Scheduler) startet automatisch innerhalb der App:
```bash
flutter run
```
Beim ersten Start führt dich der interaktive **Einrichtungsassistent** durch das Setup. Falls du bereits ein Backup-ZIP besitzt, kannst du es direkt im ersten Schritt über **Wiederherstellen** einspielen.

### 4. Externe Integrationen (Optional)
- **Google Workspace (Gmail, Kalender, Drive)**: OAuth-Clients in der Google Cloud Console einrichten gemäß **[Google Workspace Einrichtung (Deutsch)](../GOOGLE_WORKSPACE_SETUP_DE.md)** und anschließend Client-IDs sowie Client-Secret unter **Einstellungen → Integrationen** hinterlegen.
- **Microsoft 365 (Outlook Mail, Kalender, OneDrive)**: App-Registrierung im Entra Admin Center einrichten gemäß **[Microsoft 365 Einrichtung (Deutsch)](../MICROSOFT_365_SETUP_DE.md)**.

---

## 🧠 Memory, RAG & Ontologie einrichten

Ghost nutzt **ObjectBox (`6.0.0-rc`)** lokal sowohl für semantisches RAG (`objectbox_rag`) als auch für die strukturierte Ontologie (`objectbox_ontology`). Die Flutter-Plugins laden die passende native Bibliothek während `flutter build` automatisch herunter.

1. **Native Bibliotheken**: Stelle sicher, dass die ObjectBox-C-Bibliothek für dein Betriebssystem installiert ist (siehe Schritt 2).
2. **RAG & Pflicht zu lokalen Embeddings**: Wähle unter **Einstellungen → Toolbox → Speicher** einen Embedding-Provider und ein Modell aus. Aus Datenschutzgründen erfordert **Workspace-RAG** (automatische Indizierung von `.txt`, `.md`, `.json` und `.pdf` im Ordner `<workspace>/rag/`, sauber isoliert pro registriertem `workspacePath`) zwingend einen lokalen Embedding-Provider wie **Ollama** oder **LM Studio**.
3. **Ontologie & Knowledge Graph**: Standardmäßig aktiv unter **Einstellungen → Toolbox → Speicher → Ontologie**. Bietet T-Box/A-Box-Persistenz, Multi-Hop-Inferenz und System-1-geschützte Post-Turn-Faktenextraktion (siehe **[Ontologie & Knowledge-Graph-Anleitung](../ONTOLOGY_DE.md)**).

---

## 🧑‍💻 Lokale Coding-Modelle (Optional)

Das Coding-System ist standardmäßig aktiv, bleibt aber ruhend, bis ein lokaler Endpunkt antwortet. Die vorkonfigurierten Defaults zielen auf Ollama:

```bash
ollama serve
ollama pull qwen2.5-coder:1.5b-base
ollama pull qwen2.5-coder:3b
```

Für llama.cpp starte `llama-server --host 127.0.0.1 --port 8080 --ctx-size 16384` und lege einen Endpunkt mit Provider-Typ `llama_cpp` und Basis-URL `http://localhost:8080/v1` an.

Öffne **Einstellungen → Toolbox → Coding & MCP**, um Endpunkte zu prüfen, Modelle/Kontext/Schema-Modus zu bearbeiten, lazy MCP-Server zu verwalten und Verifikationsgrenzen zu setzen. Dort lässt sich das gesamte Subsystem auch deaktivieren, wenn du nur Online-Provider nutzt. Details zu Routing, MCP-Sicherheit, Patch-Verifikation und allen RPC-Methoden stehen in der **[Coding-System-Anleitung](../CODING_SYSTEM_DE.md)**.

---

## 🛡️ System-1 Entscheidungs-Middleware einrichten (Automatisch per Installer)

Ghost unterstützt eine lokale, nicht-autoregressive Entscheidungs-Middleware auf Basis von ModernBERT INT8 ONNX. Der Plattform-Installer (`install.bat` / `install.ps1` unter Windows bzw. `install.sh` unter Linux/macOS) richtet alles automatisch ein. Für die manuelle Einrichtung (erfordert **Python 3.10–3.13**, da keine `onnxruntime`-Wheels für 3.14+ existieren):
1. **Python-Abhängigkeiten**:
   ```bash
   python3.11 -m venv scripts/.venv        # oder: uv venv --python 3.11 scripts/.venv
   scripts/.venv/bin/python -m pip install -r docs/installation/requirements.txt
   ```
   `Env.resolvePythonExecutable()` (genutzt von `System1Service` sowie Kanal-STT/TTS) bevorzugt automatisch `scripts/.venv`; eine virtuelle Umgebung genügt also für System-1 und Sprachskripte.
2. **Modell-Datei**: Stelle sicher, dass `ghost_system1_int8.onnx` unter `scripts/models/ghost_system1_int8.onnx` liegt (wird vom Installer automatisch aus [Google Drive](https://drive.google.com/drive/folders/1DcD1mZ6AsOcS8GClzL-eivzxu09XyECi?usp=sharing) heruntergeladen).
3. **Aktivierung**: Öffne **Einstellungen → Sicherheit** und aktiviere die **System-1 Entscheidungs-Middleware**.

---

## 🤖 Headless ACP CLI (`bin/ghost_acp.dart`) starten

Ghost lässt sich auch komplett ohne Flutter-UI als **Agent Client Protocol (ACP)**-Server für Google Antigravity CLI (`agy`), Zed oder Dev-Container starten. Standardmäßig teilt sich die CLI `~/.ghost/ghost.json` mit der Desktop-App (oder nutzt `--isolated` / `--state-dir` für projektlokalen State):
```bash
# STDIO-Modus (geteilter ~/.ghost State)
dart bin/ghost_acp.dart --workspace /pfad/zum/projekt

# Isolierter projektlokaler State (<workspace>/.ghost)
dart bin/ghost_acp.dart --workspace /pfad/zum/projekt --isolated

# WebSocket-Modus
dart bin/ghost_acp.dart --ws --port 3001 --workspace /pfad/zum/projekt
```
Die Release-Builds kompilieren zusätzlich das eigenständige CLI-Binary `ghost_acp` (unter Windows `ghost_acp.exe`) direkt nach `ghost-releases/<platform>/`. Details zur Konfiguration und Multi-Provider-Umgebungsvariablen findest du in der **[Google Antigravity & ACP Anleitung](../ANTIGRAVITY_ACP_DE.md)**.

---

## 📦 Desktop-Releases erstellen (Linux, Windows, macOS)

### Lokaler Release-Build
Kompiliert ein eigenständiges Release-Paket für dein Betriebssystem (inklusive nativer Bibliotheken und Skripte unter `ghost-releases/`):
- **Linux & macOS** *(macOS erfordert Deployment-Target `11.0+`)*:
  ```bash
  ./scripts/build_release.sh
  ```
- **Windows (PowerShell)**:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\build_release.ps1
  ```

### Multi-Plattform CI/CD via GitHub Actions
Da Flutter Desktop jeweils native Compiler erfordert (MSVC unter Windows, Xcode unter macOS, Clang/GTK3 unter Linux), enthält Ghost eine automatische Pipeline unter [`.github/workflows/build-releases.yml`](../../.github/workflows/build-releases.yml):
- **Automatisches GitHub Release per Tag**: Beim Pushen eines Tags (`git tag v0.6.1 && git push origin v0.6.1`) baut GitHub Actions parallel **Linux (`x64`)**, **Windows (`x64`)** und **macOS (`Universal`)** und veröffentlicht `ghost-linux-x64.tar.gz`, `ghost-windows-x64.zip` und `ghost-macos-universal.zip` unter **GitHub Releases**.
- **Manueller Start**: Der Workflow kann jederzeit auf GitHub unter **Actions → Run workflow** ausgelöst werden.

---

## 🛠️ Entwickler-Hinweise & Fehlerbehebung

### 1. Code-Generierung (`build_runner`) & Headless-ObjectBox-Regel
Nach Änderungen an ObjectBox-`@Entity()`-Klassen oder `@JsonSerializable()`-Modellen Code neu generieren:
```bash
dart run build_runner build --delete-conflicting-outputs
```
> [!IMPORTANT]
> `objectbox_generator` überschreibt `lib/objectbox.g.dart` mit einem unbedingten `objectbox_flutter_libs`-Import, wodurch `dart:ui` eingezogen wird und `bin/ghost_acp.dart` nicht mehr kompiliert. Stelle danach stets den bedingten Import über `lib/engine/infra/objectbox_flutter_libs_stub.dart` wieder her.

### 2. Projekt bereinigen & Abhängigkeiten aktualisieren
```bash
flutter clean
flutter pub get
```

### 3. Wartung, Backup & Reset
Unter **Einstellungen → Zurücksetzen** lassen sich selektive verschlüsselte ZIP-Backups (`config`, `vault`, `sessions`, `skills`, `design`, `automations`, `memory`, `ontology`) erstellen, prüfen und wiederherstellen (inkl. Hot-Restore ohne Neustart für reine `ontology`-Backups), Gateway-Logs prüfen sowie ein Factory Reset auslösen.

---

## 📚 Spezialisierte Anleitungen
- **[Coding-System-Anleitung](../CODING_SYSTEM_DE.md)**: Lokale Coding-Modelle, Ontologie-Routing, MCP-Server, verifizierte Patches und der Tab „Coding & MCP“.
- **[Ontologie & Knowledge-Graph-Anleitung](../ONTOLOGY_DE.md)**: T-Box/A-Box-Architektur, interaktiver Graph-Explorer, SFT-JSONL-Export/-Import und Memory-Poisoning-Schutz.
- **[Automations & Geplante Workflows](../AUTOMATIONS_DE.md)**: Lesbare Cron-Zeitpläne, `+ Create with Prompt`, `manage_automations`-Tool und Lauf-Transkripte.
- **[Kanban & Task-Orchestrierung](../KANBAN_ORCHESTRATION_de.md)**: Multi-Agenten-Workflows, Ontologie-Routing, `/goal`, `/plan`, `/boost`, `/grill-me`, `/swarm`, `/teamwork`, `/review`, `/fix`, `/think`, `/browser`, `/agents` und `ghost_delegate_task`.
- **[System-1 Entscheidungs-Middleware](../SYSTEM1_MIDDLEWARE_DE.md)**: Lokale ModernBERT-INT8-ONNX-Engine, Risiko-Scoring und Smart-HITL.
- **[Skills Development Guide](../SKILLS_GUIDE_DE.md)**: Opt-Out-Berechtigungen, Progressive Disclosure (`ghost_load_skill`) und eigene Skills.
- **[Google Antigravity & ACP Anleitung](../ANTIGRAVITY_ACP_DE.md)**: STDIO/WebSocket-ACP-Server und Guarded Autopilot.
- **[VS Code Extension](../VSCODE_EXTENSION_DE.md)** & **[Chrome Extension](../CHROME_EXTENSION_DE.md)**
- **[Multi-Channel Setup](../CHANNELS_DE.md)** & **[STT & TTS Setup](../STT_TTS_SETUP_DE.md)**
- **[Zahlungs-, Wallet- & Binance-Einrichtung](../PAYMENTS_SETUP_DE.md)**
- **[RPC API Referenz](../RPC_API_REFERENCE_DE.md)**
