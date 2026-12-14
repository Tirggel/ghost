#!/usr/bin/env bash
# Ghost macOS Installation Wrapper (delegates to unified install.sh)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$SCRIPT_DIR/install.sh" "$@"
