#!/bin/bash
# Build, install, and register MacAgentQuota as a LaunchAgent.
set -e
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null || ! command -v python3 >/dev/null; then
  echo "Apple Command Line Tools are required. Install them with:"
  echo "    xcode-select --install"
  exit 1
fi

echo "1/2 Building MacAgentQuota..."
bash build.sh

echo "2/2 Installing app and enabling launch at login..."
mkdir -p "$HOME/Applications"
LABEL="com.macagentquota.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
pkill -x MacAgentQuota 2>/dev/null || true

rm -rf "$HOME/Applications/MacAgentQuota.app"
cp -R build/MacAgentQuota.app "$HOME/Applications/"

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$HOME/Applications/MacAgentQuota.app/Contents/MacOS/MacAgentQuota</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PL

launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo ""
echo "Installed! MacAgentQuota is now running in the top-right corner of your desktop."
echo "Drag to reposition; right-click or use the menu bar icon to switch size, appearance, or refresh."
