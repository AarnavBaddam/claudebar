#!/bin/bash
# Relays a Claude Code hook payload (JSON on stdin) to the ClaudeBar app's
# unix socket, tagging it with this session's terminal device so the app
# can route answers back to the right pane. Exits 0 no matter what — a
# missing or stopped ClaudeBar should never break your Claude Code session.
SOCKET="$HOME/.claudebar/claudebar.sock"

if [ ! -S "$SOCKET" ]; then
  cat > /dev/null
  exit 0
fi

# Hooks inherit the controlling terminal of the claude process, so our own
# tty IS the session's tty ("??" when headless, e.g. the desktop app).
CLAUDEBAR_TTY=$(ps -o tty= -p $$ 2>/dev/null | tr -d ' ')
export CLAUDEBAR_TTY

python3 - <<'PY' 2>/dev/null | /usr/bin/nc -U -w 1 "$SOCKET" 2>/dev/null
import json, os, sys
try:
    payload = json.load(sys.stdin)
except Exception:
    sys.exit(0)
tty = os.environ.get("CLAUDEBAR_TTY", "")
if tty and tty not in ("??", "-"):
    payload["claudebar_tty"] = "/dev/" + tty
print(json.dumps(payload))
PY

exit 0
