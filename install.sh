#!/bin/bash
# ClaudeBar installer:
#   1. copies the app to ~/Applications
#   2. copies the hook relay script to ~/.claudebar
#   3. registers the relay in ~/.claude/settings.json (merged, never clobbered)
#   4. writes a starter config if you don't have one
set -euo pipefail
cd "$(dirname "$0")"

APP_SRC="build/ClaudeBar.app"
APP_DEST="$HOME/Applications/ClaudeBar.app"
CLAUDEBAR_DIR="$HOME/.claudebar"
SETTINGS="$HOME/.claude/settings.json"

if [ ! -d "$APP_SRC" ]; then
  echo "No build found — run 'make' first." >&2
  exit 1
fi

echo "Installing app to $APP_DEST"
mkdir -p "$HOME/Applications" "$CLAUDEBAR_DIR" "$HOME/.claude"
# Stop the launchd job first, or it would restart the old app mid-install.
AGENT_LABEL="dev.claudebar.app"
AGENT_PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
launchctl bootout "gui/$(id -u)/$AGENT_LABEL" 2>/dev/null || true
pkill -x ClaudeBar 2>/dev/null && sleep 1 || true
rm -rf "$APP_DEST"
cp -R "$APP_SRC" "$APP_DEST"

echo "Installing hook relay to $CLAUDEBAR_DIR"
cp hooks/claudebar-relay.sh hooks/claudebar-board.sh hooks/claudebar-board.ts "$CLAUDEBAR_DIR/"
chmod +x "$CLAUDEBAR_DIR/claudebar-relay.sh" "$CLAUDEBAR_DIR/claudebar-board.sh"

if [ ! -f "$CLAUDEBAR_DIR/config.json" ]; then
  echo "Writing starter config to $CLAUDEBAR_DIR/config.json"
  cat > "$CLAUDEBAR_DIR/config.json" <<'EOF'
{
  "skills": ["/ponytail-audit"],
  "showUsage": true,
  "offerSkipPermissions": true
}
EOF
fi

echo "Registering Claude Code hooks in $SETTINGS"
python3 - "$SETTINGS" "$CLAUDEBAR_DIR/claudebar-relay.sh" <<'PYEOF'
import json, os, sys

settings_path, relay = sys.argv[1], sys.argv[2]
settings = {}
if os.path.exists(settings_path):
    with open(settings_path) as f:
        settings = json.load(f)

hooks = settings.setdefault("hooks", {})
relay_hook = {"type": "command", "command": relay}

for event in ["SessionStart", "SessionEnd", "Notification", "Stop", "UserPromptSubmit", "PreToolUse"]:
    entries = hooks.setdefault(event, [])
    already = any(
        h.get("command") == relay
        for entry in entries
        for h in entry.get("hooks", [])
    )
    if not already:
        entries.append({"hooks": [relay_hook]})

with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
print("  hooks registered")
PYEOF

echo
# launchd starts ClaudeBar at login and reopens it if it crashes.
# "Quit ClaudeBar" exits cleanly, so it stays quit until the next login.
echo "Installing launch agent to $AGENT_PLIST"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$AGENT_LABEL</string>
  <key>ProgramArguments</key><array><string>$APP_DEST/Contents/MacOS/ClaudeBar</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>StandardErrorPath</key><string>$CLAUDEBAR_DIR/claudebar.log</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
EOF

echo
echo "Done! Launching ClaudeBar…"
launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
echo
echo "First-run checklist:"
echo "  • macOS will ask for Accessibility access (needed to press keys"
echo "    in your terminal) — approve it in System Settings."
echo "  • The Claude pet now lives next to your Control Strip. Tap it"
echo "    to open the full Claude bar; typing 'claude' opens it too."
echo "  • Allow notifications so you hear when Claude finishes."
