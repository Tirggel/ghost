#!/usr/bin/env bash
set -eu

# ObjectBox macOS Installation Script
# https://github.com/objectbox/objectbox-c/releases

cLibVersion=6.0.0-rc
cLibArgs="$*"

echo "Installing ObjectBox native library for macOS (v${cLibVersion})..."
bash <(curl -s https://raw.githubusercontent.com/objectbox/objectbox-c/main/download.sh) ${cLibArgs} ${cLibVersion}
