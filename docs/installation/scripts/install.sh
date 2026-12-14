#!/usr/bin/env bash
# Ghost Cross-Platform Installer (Linux & macOS)
# Supports both unpacked GitHub Release bundles and cloned source repositories.
# Installs OS runtime dependencies, ObjectBox (6.0.0-rc), Python 3.10-3.13 venv +
# requirements, and downloads System-1 (and model files) from Google Drive.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

OBJECTBOX_VERSION="6.0.0-rc"
GDRIVE_MODELS_URL="https://drive.google.com/drive/folders/1DcD1mZ6AsOcS8GClzL-eivzxu09XyECi"

SKIP_SYSTEM_DEPS=false
SKIP_SYSTEM1=false
FORCE_DOWNLOAD=false
START_APP=false
AUTO_YES=false

usage() {
  cat <<'EOF'
Ghost Installer (Linux & macOS)

Usage:
  ./install.sh [options]

Options:
  --skip-system-deps   Skip OS package manager / runtime dependency installation
  --skip-system1       Skip downloading System-1 / voice models
  --force              Re-download ObjectBox and System-1 models even if present
  --start              Launch Ghost after installation completes
  -y, --yes            Non-interactive mode (assume yes where supported)
  -h, --help           Show this help message

Environment variables:
  GHOST_SYSTEM1_MODEL_URL   Optional direct URL override for ghost_system1_int8.onnx
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-system-deps) SKIP_SYSTEM_DEPS=true ;;
    --skip-system1) SKIP_SYSTEM1=true ;;
    --force) FORCE_DOWNLOAD=true ;;
    --start) START_APP=true ;;
    -y|--yes) AUTO_YES=true ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
  shift
done

OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"

# Delegate to PowerShell if invoked from Git Bash / MSYS2 / Cygwin on Windows
if [[ "$OS_NAME" == MINGW* || "$OS_NAME" == MSYS* || "$OS_NAME" == CYGWIN* ]]; then
  echo "Detected Windows shell ($OS_NAME); delegating to install.ps1..."
  exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$SCRIPT_DIR/install.ps1"
fi

# Detect whether we are running inside an unpacked release or the source repo
resolve_root_dir() {
  if [[ -f "$SCRIPT_DIR/ghost" || -f "$SCRIPT_DIR/ghost_acp" || -d "$SCRIPT_DIR/Ghost.app" ]]; then
    INSTALL_MODE="release"
    GHOST_ROOT="$SCRIPT_DIR"
  elif [[ -f "$SCRIPT_DIR/pubspec.yaml" ]]; then
    INSTALL_MODE="source"
    GHOST_ROOT="$SCRIPT_DIR"
  elif [[ -f "$SCRIPT_DIR/../../../pubspec.yaml" ]]; then
    INSTALL_MODE="source"
    GHOST_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
  elif [[ -f "$PWD/ghost" || -f "$PWD/ghost_acp" || -d "$PWD/Ghost.app" ]]; then
    INSTALL_MODE="release"
    GHOST_ROOT="$PWD"
  elif [[ -f "$PWD/pubspec.yaml" ]]; then
    INSTALL_MODE="source"
    GHOST_ROOT="$PWD"
  else
    echo "Error: Could not detect Ghost release bundle or source repository." >&2
    exit 1
  fi
}

resolve_root_dir

SCRIPTS_DIR="$GHOST_ROOT/scripts"
MODELS_DIR="$SCRIPTS_DIR/models"
VENV_DIR="$SCRIPTS_DIR/.venv"
VENV_PYTHON="$VENV_DIR/bin/python"

mkdir -p "$SCRIPTS_DIR" "$MODELS_DIR"

log_step() { echo ""; echo "==> $1"; }
log_info() { echo "    $1"; }
log_warn() { echo "    [WARN] $1" >&2; }

SUDO=""
if [[ "$(id -u)" -ne 0 ]] && command -v sudo >/dev/null 2>&1; then
  SUDO="sudo"
fi

run_privileged() {
  if [[ -n "$SUDO" ]]; then
    "$SUDO" "$@"
  else
    "$@"
  fi
}

install_apt_first_available() {
  local pkg
  for pkg in "$@"; do
    if apt-cache show "$pkg" >/dev/null 2>&1; then
      run_privileged apt-get install -y "$pkg"
      return 0
    fi
  done
  log_warn "None of candidate packages found in apt: $*"
  return 0
}

install_linux_system_deps() {
  log_step "Installing Linux runtime dependencies"
  if command -v apt-get >/dev/null 2>&1; then
    run_privileged apt-get update -y
    install_apt_first_available libgtk-3-0t64 libgtk-3-0
    install_apt_first_available libasound2t64 libasound2
    install_apt_first_available libjsoncpp26 libjsoncpp25 libjsoncpp24 libjsoncpp-dev
    run_privileged apt-get install -y \
      libsecret-1-0 liblzma5 libstdc++6 zenity ffmpeg curl unzip ca-certificates \
      python3 python3-venv python3-pip
    if [[ "$INSTALL_MODE" == "source" ]]; then
      log_info "Source mode detected: ensuring desktop build toolchains are installed..."
      run_privileged apt-get install -y \
        clang cmake ninja-build pkg-config \
        libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev libasound2-dev || true
    fi
  elif command -v dnf >/dev/null 2>&1; then
    run_privileged dnf install -y \
      gtk3 libsecret jsoncpp alsa-lib xz-libs libstdc++ zenity curl unzip ca-certificates \
      python3 python3-pip || true
    run_privileged dnf install -y ffmpeg-free || run_privileged dnf install -y ffmpeg || log_warn "Could not install ffmpeg automatically via dnf."
    if [[ "$INSTALL_MODE" == "source" ]]; then
      run_privileged dnf install -y clang cmake ninja-build pkgconf-pkg-config gtk3-devel libsecret-devel jsoncpp-devel alsa-lib-devel xz-devel || true
    fi
  elif command -v pacman >/dev/null 2>&1; then
    run_privileged pacman -Sy --noconfirm --needed \
      gtk3 libsecret jsoncpp alsa-lib xz zenity ffmpeg curl unzip ca-certificates python python-pip || true
    if [[ "$INSTALL_MODE" == "source" ]]; then
      run_privileged pacman -S --noconfirm --needed clang cmake ninja pkgconf || true
    fi
  elif command -v zypper >/dev/null 2>&1; then
    run_privileged zypper --non-interactive install \
      libgtk-3-0 libsecret-1-0 libasound2 zenity ffmpeg curl unzip ca-certificates python3 python3-pip || true
    install_zypper_jsoncpp=false
    run_privileged zypper --non-interactive install libjsoncpp25 || run_privileged zypper --non-interactive install jsoncpp-devel || true
  else
    log_warn "Unsupported Linux package manager. Please ensure GTK3, libsecret, jsoncpp, ALSA, zenity, ffmpeg, curl, and Python 3.10-3.13 are installed."
  fi
}

install_macos_system_deps() {
  log_step "Checking macOS runtime environment & Gatekeeper attributes"
  if [[ "$INSTALL_MODE" == "release" ]]; then
    if [[ -d "$GHOST_ROOT/Ghost.app" ]]; then
      log_info "Clearing Gatekeeper quarantine attribute on Ghost.app..."
      xattr -dr com.apple.quarantine "$GHOST_ROOT/Ghost.app" 2>/dev/null || true
    fi
    if [[ -f "$GHOST_ROOT/ghost_acp" ]]; then
      xattr -dr com.apple.quarantine "$GHOST_ROOT/ghost_acp" 2>/dev/null || true
      chmod +x "$GHOST_ROOT/ghost_acp"
    fi
  fi

  if command -v brew >/dev/null 2>&1; then
    if ! command -v ffmpeg >/dev/null 2>&1; then
      log_info "Installing ffmpeg via Homebrew..."
      brew install ffmpeg || log_warn "ffmpeg installation via Homebrew failed."
    else
      log_info "ffmpeg already installed."
    fi
    if ! find_compatible_python >/dev/null 2>&1; then
      log_info "Installing python@3.11 via Homebrew (required for onnxruntime)..."
      brew install python@3.11 || log_warn "python@3.11 installation via Homebrew failed."
    fi
  else
    log_warn "Homebrew not found. Checking for ffmpeg and Python 3.10-3.13..."
  fi
}

install_objectbox() {
  log_step "Checking ObjectBox native library (v$OBJECTBOX_VERSION)"
  local obx_arch=""
  case "$ARCH_NAME" in
    x86_64|amd64) obx_arch="x64" ;;
    aarch64|arm64) obx_arch="arm64" ;;
    *) obx_arch="$ARCH_NAME" ;;
  esac

  if [[ "$OS_NAME" == "Linux" ]]; then
    local target_lib="$GHOST_ROOT/lib/libobjectbox.so"
    if [[ "$INSTALL_MODE" == "release" ]]; then
      if [[ -f "$target_lib" && "$FORCE_DOWNLOAD" != "true" ]]; then
        log_info "ObjectBox found at $target_lib"
        return 0
      fi
      mkdir -p "$GHOST_ROOT/lib"
      local tmp_dir
      tmp_dir="$(mktemp -d)"
      local url="https://github.com/objectbox/objectbox-c/releases/download/v${OBJECTBOX_VERSION}/objectbox-linux-${obx_arch}.tar.gz"
      log_info "Downloading $url ..."
      curl -fL "$url" -o "$tmp_dir/objectbox.tar.gz"
      tar -xzf "$tmp_dir/objectbox.tar.gz" -C "$tmp_dir"
      cp "$tmp_dir/lib/libobjectbox.so" "$target_lib"
      rm -rf "$tmp_dir"
      log_info "Installed $target_lib"
    else
      if [[ -f "/usr/lib/libobjectbox.so" && "$FORCE_DOWNLOAD" != "true" ]]; then
        log_info "System ObjectBox found at /usr/lib/libobjectbox.so"
        return 0
      fi
      if [[ -f "$GHOST_ROOT/docs/installation/scripts/download.sh" ]]; then
        bash "$GHOST_ROOT/docs/installation/scripts/download.sh" --install "$OBJECTBOX_VERSION" Linux "$ARCH_NAME"
      else
        log_warn "download.sh not found; skipping system-wide ObjectBox install."
      fi
    fi
  elif [[ "$OS_NAME" == "Darwin" ]]; then
    if [[ "$INSTALL_MODE" == "release" ]]; then
      local app_fw="$GHOST_ROOT/Ghost.app/Contents/Frameworks/libobjectbox.dylib"
      local rel_lib="$GHOST_ROOT/lib/libobjectbox.dylib"
      if [[ -f "$app_fw" && "$FORCE_DOWNLOAD" != "true" ]]; then
        log_info "ObjectBox found at $app_fw"
        return 0
      fi
      local tmp_dir
      tmp_dir="$(mktemp -d)"
      local url="https://github.com/objectbox/objectbox-c/releases/download/v${OBJECTBOX_VERSION}/objectbox-macos-universal.zip"
      log_info "Downloading $url ..."
      curl -fL "$url" -o "$tmp_dir/objectbox.zip"
      unzip -qo "$tmp_dir/objectbox.zip" -d "$tmp_dir"
      if [[ -d "$GHOST_ROOT/Ghost.app/Contents" ]]; then
        mkdir -p "$GHOST_ROOT/Ghost.app/Contents/Frameworks"
        cp "$tmp_dir/lib/libobjectbox.dylib" "$app_fw"
      fi
      mkdir -p "$GHOST_ROOT/lib"
      cp "$tmp_dir/lib/libobjectbox.dylib" "$rel_lib"
      rm -rf "$tmp_dir"
      log_info "Installed libobjectbox.dylib"
    else
      if [[ -f "/usr/local/lib/libobjectbox.dylib" && "$FORCE_DOWNLOAD" != "true" ]]; then
        log_info "System ObjectBox found at /usr/local/lib/libobjectbox.dylib"
        return 0
      fi
      if [[ -f "$GHOST_ROOT/docs/installation/scripts/download.sh" ]]; then
        bash "$GHOST_ROOT/docs/installation/scripts/download.sh" --install "$OBJECTBOX_VERSION" Darwin universal
      fi
    fi
  fi
}

is_python_compatible() {
  local py="$1"
  [[ -x "$py" ]] || command -v "$py" >/dev/null 2>&1 || return 1
  "$py" -c 'import sys; raise SystemExit(0 if (3, 10) <= sys.version_info[:2] <= (3, 13) else 1)' >/dev/null 2>&1
}

find_compatible_python() {
  local candidates=(
    "$VENV_PYTHON"
    "python3.11"
    "python3.12"
    "python3.13"
    "python3.10"
    "/opt/homebrew/opt/python@3.11/bin/python3.11"
    "/opt/homebrew/opt/python@3.12/bin/python3.12"
    "/usr/local/opt/python@3.11/bin/python3.11"
    "/usr/local/opt/python@3.12/bin/python3.12"
    "python3"
  )
  local c
  for c in "${candidates[@]}"; do
    if is_python_compatible "$c"; then
      if [[ -x "$c" ]]; then
        echo "$c"
      else
        command -v "$c"
      fi
      return 0
    fi
  done
  return 1
}

ensure_uv() {
  if command -v uv >/dev/null 2>&1; then
    return 0
  fi
  if [[ -x "$HOME/.local/bin/uv" ]]; then
    export PATH="$HOME/.local/bin:$PATH"
    return 0
  fi
  if [[ -x "$HOME/.cargo/bin/uv" ]]; then
    export PATH="$HOME/.cargo/bin:$PATH"
    return 0
  fi
  log_info "No Python 3.10-3.13 interpreter found locally; installing uv to provision Python 3.11..."
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  command -v uv >/dev/null 2>&1
}

resolve_requirements_file() {
  local candidates=(
    "$SCRIPTS_DIR/requirements.txt"
    "$GHOST_ROOT/docs/installation/requirements.txt"
    "$SCRIPTS_DIR/requirements-system1.txt"
  )
  local f
  for f in "${candidates[@]}"; do
    if [[ -f "$f" ]]; then
      echo "$f"
      return 0
    fi
  done
  return 1
}

setup_python_venv() {
  log_step "Setting up Python 3.10-3.13 virtual environment & requirements"

  local req_file
  req_file="$(resolve_requirements_file || true)"
  if [[ -z "$req_file" ]]; then
    log_warn "No requirements.txt found; skipping Python package installation."
    return 0
  fi
  log_info "Using requirements file: $req_file"

  if is_python_compatible "$VENV_PYTHON"; then
    log_info "Existing virtualenv is compatible: $("$VENV_PYTHON" --version)"
  else
    rm -rf "$VENV_DIR"
    local py_exe
    py_exe="$(find_compatible_python || true)"
    if [[ -n "$py_exe" ]]; then
      log_info "Creating virtualenv with $py_exe ($("$py_exe" --version))..."
      "$py_exe" -m venv "$VENV_DIR"
    else
      if ensure_uv; then
        log_info "Provisioning Python 3.11 virtualenv via uv..."
        uv venv --python 3.11 --seed "$VENV_DIR"
      else
        echo "Error: Python 3.10-3.13 is required for onnxruntime, and automatic provisioning failed." >&2
        exit 1
      fi
    fi
  fi

  log_info "Installing Python dependencies into $VENV_DIR ..."
  "$VENV_PYTHON" -m pip install --upgrade pip
  "$VENV_PYTHON" -m pip install -r "$req_file"

  # Ensure gdown is present even if requirements-system1.txt was the only file found
  if ! "$VENV_PYTHON" -c "import gdown" >/dev/null 2>&1; then
    "$VENV_PYTHON" -m pip install "gdown>=5.2.0"
  fi
}

flatten_downloaded_models() {
  local target_dir="$1"
  local f base
  while IFS= read -r -d '' f; do
    base="$(basename "$f")"
    if [[ "$(dirname "$f")" != "$target_dir" ]]; then
      mv -f "$f" "$target_dir/$base"
    fi
  done < <(find "$target_dir" -mindepth 2 -type f \( -name "*.onnx" -o -name "*.onnx.json" \) -print0)
  find "$target_dir" -mindepth 1 -type d -empty -delete 2>/dev/null || true
}

download_system1_models() {
  if [[ "$SKIP_SYSTEM1" == "true" ]]; then
    log_step "Skipping System-1 model download (--skip-system1)"
    return 0
  fi

  log_step "Checking System-1 model (ghost_system1_int8.onnx)"
  local model_path="$MODELS_DIR/ghost_system1_int8.onnx"

  if [[ -f "$model_path" && "$FORCE_DOWNLOAD" != "true" ]]; then
    local size_bytes
    size_bytes="$(wc -c < "$model_path" | tr -d ' ')"
    if [[ "${size_bytes:-0}" -gt 10000000 ]]; then
      log_info "System-1 model already present ($model_path, $((size_bytes / 1024 / 1024)) MB)."
      precache_tokenizer
      return 0
    fi
  fi

  if [[ -n "${GHOST_SYSTEM1_MODEL_URL:-}" ]]; then
    log_info "Downloading System-1 model from GHOST_SYSTEM1_MODEL_URL..."
    curl -fL "$GHOST_SYSTEM1_MODEL_URL" -o "$model_path"
  else
    log_info "Downloading System-1 & model files from Google Drive..."
    if ! "$VENV_PYTHON" -m gdown --folder "$GDRIVE_MODELS_URL" -O "$MODELS_DIR" --remaining-ok; then
      log_warn "Google Drive download failed. You can download manually from:"
      log_warn "  $GDRIVE_MODELS_URL"
      log_warn "and place ghost_system1_int8.onnx in: $MODELS_DIR"
      return 1
    fi
    flatten_downloaded_models "$MODELS_DIR"
  fi

  if [[ ! -f "$model_path" ]]; then
    log_warn "ghost_system1_int8.onnx was not found in $MODELS_DIR after download."
    log_warn "Please verify the Google Drive folder contents: $GDRIVE_MODELS_URL"
    return 1
  fi

  log_info "System-1 model installed at: $model_path"
  precache_tokenizer
}

precache_tokenizer() {
  if [[ -x "$VENV_PYTHON" ]]; then
    log_info "Pre-caching ModernBERT tokenizer (answerdotai/ModernBERT-base)..."
    "$VENV_PYTHON" -c "from transformers import AutoTokenizer; AutoTokenizer.from_pretrained('answerdotai/ModernBERT-base')" >/dev/null 2>&1 || \
      log_warn "Could not pre-cache ModernBERT tokenizer (it will download on first System-1 start)."
  fi
}

sync_macos_bundle_scripts() {
  if [[ "$OS_NAME" == "Darwin" && -d "$GHOST_ROOT/Ghost.app/Contents/Resources" ]]; then
    local res_scripts="$GHOST_ROOT/Ghost.app/Contents/Resources/scripts"
    mkdir -p "$res_scripts"
    # Link models and .venv so both Ghost.app and ghost_acp share one copy
    if [[ -d "$MODELS_DIR" && ! -e "$res_scripts/models" ]]; then
      ln -s "$MODELS_DIR" "$res_scripts/models"
    fi
    if [[ -d "$VENV_DIR" && ! -e "$res_scripts/.venv" ]]; then
      ln -s "$VENV_DIR" "$res_scripts/.venv"
    fi
  fi
}

install_linux_desktop_entry() {
  if [[ "$OS_NAME" != "Linux" || "$INSTALL_MODE" != "release" || ! -x "$GHOST_ROOT/ghost" ]]; then
    return 0
  fi
  local icon_src="$GHOST_ROOT/data/flutter_assets/assets/icons/logo/ghost.png"
  local icon_dir="$HOME/.local/share/icons/hicolor/256x256/apps"
  local app_dir="$HOME/.local/share/applications"
  mkdir -p "$icon_dir" "$app_dir"
  if [[ -f "$icon_src" ]]; then
    cp -f "$icon_src" "$icon_dir/ghost.png"
  fi
  cat > "$app_dir/ghost.desktop" <<EOF
[Desktop Entry]
Name=Ghost
Comment=Ghost — Personal AI Assistant
Exec=$GHOST_ROOT/ghost
Icon=ghost
Terminal=false
Type=Application
Categories=Utility;Development;
StartupWMClass=com.example.ghost
EOF
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$app_dir" >/dev/null 2>&1 || true
  log_info "Registered Linux desktop launcher & icon ($app_dir/ghost.desktop)"
}

launch_ghost() {
  log_step "Starting Ghost"
  if [[ "$INSTALL_MODE" == "release" ]]; then
    if [[ "$OS_NAME" == "Darwin" && -d "$GHOST_ROOT/Ghost.app" ]]; then
      open "$GHOST_ROOT/Ghost.app"
    elif [[ -x "$GHOST_ROOT/ghost" ]]; then
      exec "$GHOST_ROOT/ghost"
    else
      log_warn "No Ghost executable found in $GHOST_ROOT"
    fi
  else
    cd "$GHOST_ROOT"
    exec flutter run
  fi
}

echo "============================================================"
echo "  Ghost Installer ($OS_NAME / $ARCH_NAME — Mode: $INSTALL_MODE)"
echo "  Target directory: $GHOST_ROOT"
echo "============================================================"

if [[ "$SKIP_SYSTEM_DEPS" != "true" ]]; then
  if [[ "$OS_NAME" == "Linux" ]]; then
    install_linux_system_deps
  elif [[ "$OS_NAME" == "Darwin" ]]; then
    install_macos_system_deps
  else
    echo "Unsupported OS: $OS_NAME" >&2
    exit 1
  fi
fi

install_objectbox
setup_python_venv
download_system1_models || true
sync_macos_bundle_scripts
install_linux_desktop_entry

echo ""
echo "============================================================"
echo "  Ghost installation complete!"
echo "  - Python venv : $VENV_PYTHON"
echo "  - System-1    : $MODELS_DIR/ghost_system1_int8.onnx"
if [[ "$INSTALL_MODE" == "release" ]]; then
  if [[ "$OS_NAME" == "Darwin" ]]; then
    echo "  - Start Ghost : open \"$GHOST_ROOT/Ghost.app\""
  else
    echo "  - Start Ghost : \"$GHOST_ROOT/ghost\""
  fi
else
  echo "  - Start Ghost : flutter run"
fi
echo "============================================================"

if [[ "$START_APP" == "true" ]]; then
  launch_ghost
fi
