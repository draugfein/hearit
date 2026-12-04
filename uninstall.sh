#!/usr/bin/env bash
set -euo pipefail

PLUGIN_ID="org.hearit.loopback"
TARGET_DIR="$HOME/.local/share/plasma/plasmoids/$PLUGIN_ID"

if command -v kpackagetool6 >/dev/null 2>&1; then
    kpackagetool6 --type Plasma/Applet --remove "$PLUGIN_ID" || true
fi

rm -rf "$TARGET_DIR"
echo "Uninstalled $PLUGIN_ID."
