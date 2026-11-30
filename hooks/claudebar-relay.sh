#!/bin/bash
# Relays a Claude Code hook payload (JSON on stdin) to the ClaudeBar app's
# unix socket. Exits 0 no matter what — a missing or stopped ClaudeBar
# should never break your Claude Code session.
SOCKET="$HOME/.claudebar/claudebar.sock"

if [ ! -S "$SOCKET" ]; then
  cat > /dev/null
  exit 0
fi

payload=$(cat)

# Tag the event with the terminal tab (tty) and app running this session,
# so tapping a session on the Touch Bar can jump straight to it. The hook
# itself has no tty; the `claude` process up the parent chain does.
# PreToolUse fires on every tool call, so it skips the lookup; the
# session's other events carry it.
tty=""
pid=$$
case "$payload" in *'"hook_event_name":"PreToolUse"'*) pid=1 ;; esac
[ "$pid" -gt 1 ] && for _ in 1 2 3 4 5 6 7 8; do
  t=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
  if [ -n "$t" ] && [ "$t" != "??" ]; then tty="/dev/$t"; break; fi
  pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  [ -z "$pid" ] || [ "$pid" -le 1 ] && break
done
tty=$(printf '%s' "$tty" | tr -cd 'A-Za-z0-9/')
app=$(printf '%s' "${__CFBundleIdentifier:-}" | tr -cd 'A-Za-z0-9.-')

if [ "${payload:0:1}" = "{" ] && [ "${payload:1:1}" != "}" ]; then
  payload="{\"claudebar_tty\":\"$tty\",\"claudebar_app\":\"$app\",${payload:1}"
fi
printf '%s' "$payload" | /usr/bin/nc -U -w 1 "$SOCKET" 2>/dev/null

exit 0
