#!/usr/bin/env bash
# Lokales Build-Skript für Ghost (Linux & macOS)
# Kompiliert die Flutter-Desktop-App sowie das ghost_acp CLI-Binary
# und legt das fertige Paket in ./ghost-releases/<platform>/ ab.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

OS_NAME="$(uname -s)"

echo "🚀 Starte Ghost Release-Build auf $OS_NAME..."
flutter pub get

if [[ "$OS_NAME" == "Linux" ]]; then
  echo "📦 Kompiliere Linux Release (flutter build linux --release + ghost_acp)..."
  flutter build linux --release

  mkdir -p ghost-releases/linux/scripts
  cp -r build/linux/x64/release/bundle/* ghost-releases/linux/
  dart build cli --target=bin/ghost_acp.dart -o build/cli/linux_x64
  cp build/cli/linux_x64/bundle/bin/ghost_acp ghost-releases/linux/ghost_acp
  if [ -d build/cli/linux_x64/bundle/lib ]; then
    mkdir -p ghost-releases/linux/lib
    cp -r build/cli/linux_x64/bundle/lib/* ghost-releases/linux/lib/ 2>/dev/null || true
  fi
  chmod +x ghost-releases/linux/ghost_acp
  cp scripts/stt.py scripts/tts.py scripts/system1_daemon.py scripts/requirements-system1.txt ghost-releases/linux/scripts/
  cp docs/installation/requirements.txt ghost-releases/linux/scripts/requirements.txt
  cp docs/installation/scripts/install.sh ghost-releases/linux/install.sh
  chmod +x ghost-releases/linux/install.sh
  if [ -d scripts/models ]; then
    mkdir -p ghost-releases/linux/scripts/models
    cp -r scripts/models/* ghost-releases/linux/scripts/models/ 2>/dev/null || true
  fi
  echo "✅ Linux Release fertiggestellt unter: ghost-releases/linux/"

elif [[ "$OS_NAME" == "Darwin" ]]; then
  echo "📦 Kompiliere macOS Release (flutter build macos --release + ghost_acp)..."
  flutter build macos --release

  mkdir -p ghost-releases/mac/scripts
  cp -R build/macos/Build/Products/Release/Ghost.app ghost-releases/mac/
  dart build cli --target=bin/ghost_acp.dart -o build/cli/macos
  cp build/cli/macos/bundle/bin/ghost_acp ghost-releases/mac/ghost_acp
  if [ -d build/cli/macos/bundle/lib ]; then
    mkdir -p ghost-releases/mac/lib
    cp -r build/cli/macos/bundle/lib/* ghost-releases/mac/lib/ 2>/dev/null || true
  fi
  chmod +x ghost-releases/mac/ghost_acp
  cp scripts/stt.py scripts/tts.py scripts/system1_daemon.py scripts/requirements-system1.txt ghost-releases/mac/scripts/
  cp docs/installation/requirements.txt ghost-releases/mac/scripts/requirements.txt
  cp docs/installation/scripts/install.sh ghost-releases/mac/install.sh
  chmod +x ghost-releases/mac/install.sh
  mkdir -p ghost-releases/mac/Ghost.app/Contents/Resources/scripts
  cp scripts/stt.py scripts/tts.py scripts/system1_daemon.py scripts/requirements-system1.txt ghost-releases/mac/Ghost.app/Contents/Resources/scripts/
  cp docs/installation/requirements.txt ghost-releases/mac/Ghost.app/Contents/Resources/scripts/requirements.txt
  if [ -d scripts/models ]; then
    mkdir -p ghost-releases/mac/scripts/models
    cp -r scripts/models/* ghost-releases/mac/scripts/models/ 2>/dev/null || true
  fi
  echo "✅ macOS Release fertiggestellt unter: ghost-releases/mac/"
else
  echo "❌ Unbekanntes Betriebssystem: $OS_NAME (für Windows bitte scripts/build_release.ps1 nutzen)"
  exit 1
fi
