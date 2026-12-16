#!/bin/sh
# Installs a login agent that keeps the M.M.O. 7+ key mapping applied,
# including after the mouse is unplugged and plugged back in.
#
# Usage: scripts/install.sh [f14|numpad]
set -eu

preset="${1:-f14}"
case "$preset" in
    f14|numpad) ;;
    *) echo "usage: $0 [f14|numpad]" >&2; exit 64 ;;
esac

label="com.mmo7.remap"
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
bin_dir="$HOME/.local/bin"
agents_dir="$HOME/Library/LaunchAgents"
log_dir="$HOME/Library/Logs"
plist="$agents_dir/$label.plist"
domain="gui/$(id -u)"

swift build -c release --package-path "$project_dir"

# Stop a previous install before replacing its binary.
launchctl bootout "$domain/$label" 2>/dev/null || true
sleep 1

mkdir -p "$bin_dir" "$agents_dir" "$log_dir"
cp "$project_dir/.build/release/mmo7" "$bin_dir/mmo7"

cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>$bin_dir/mmo7</string>
        <string>remap</string>
        <string>--watch</string>
        <string>--keys</string>
        <string>$preset</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$log_dir/mmo7.log</string>
    <key>StandardErrorPath</key>
    <string>$log_dir/mmo7.log</string>
</dict>
</plist>
EOF

launchctl bootstrap "$domain" "$plist"
echo "Installed $label with the '$preset' preset. Log: $log_dir/mmo7.log"
echo "The mapping only takes effect once $bin_dir/mmo7 has Input Monitoring"
echo "(System Settings > Privacy & Security > Input Monitoring). Check the log."
