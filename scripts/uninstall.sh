#!/bin/sh
# Removes the login agent installed by install.sh and clears the key mapping.
set -eu

label="com.mmo7.remap"
bin="$HOME/.local/bin/mmo7"

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$label.plist"

if [ -x "$bin" ]; then
    "$bin" unmap || true
    rm -f "$bin"
fi
echo "Removed $label."
