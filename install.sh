#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$SCRIPT_DIR/package"
PLUGIN_ID="org.hearit.loopback"
TARGET_DIR="$HOME/.local/share/plasma/plasmoids/$PLUGIN_ID"

chmod +x "$PKG_DIR/contents/scripts/loopback.py"

if command -v kpackagetool6 >/dev/null 2>&1; then
    if kpackagetool6 --type Plasma/Applet --show "$PLUGIN_ID" >/dev/null 2>&1; then
        kpackagetool6 --type Plasma/Applet --upgrade "$PKG_DIR"
    else
        kpackagetool6 --type Plasma/Applet --install "$PKG_DIR"
    fi
else
    mkdir -p "$HOME/.local/share/plasma/plasmoids"
    rm -rf "$TARGET_DIR"
    cp -r "$PKG_DIR" "$TARGET_DIR"
fi

echo "Installed $PLUGIN_ID to $TARGET_DIR"
echo "Right-click your KDE panel -> Add Widgets -> search for 'HearIt Audio Loopback'."
