#!/bin/bash
# Uninstall MacAgentQuota, LaunchAgent, and local cache.
set -e

LABEL="com.macagentquota.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
rm -f "$PLIST"
pkill -x MacAgentQuota 2>/dev/null || true
rm -rf "$HOME/Applications/MacAgentQuota.app"
rm -rf "$HOME/.mac-agent-quota"

echo "MacAgentQuota has been uninstalled."
