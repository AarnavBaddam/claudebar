#!/bin/bash
# Opens the ponytail band task board. Rebuilds it first from the band's CSV
# ledgers when bun and the ponytail plugin are installed; otherwise opens
# the last board ponytail wrote.
DIR="$HOME/.config/ponytail/band"
BOARD_TS=$(ls "$HOME"/.claude/plugins/cache/*/ponytail/*/hooks/band/board.ts 2>/dev/null | sort -V | tail -1)
BUN=$(command -v bun || ls /opt/homebrew/bin/bun /usr/local/bin/bun "$HOME/.bun/bin/bun" 2>/dev/null | head -1)

if [ -n "$BOARD_TS" ] && [ -n "$BUN" ]; then
  "$BUN" "$(dirname "$0")/claudebar-board.ts" "$BOARD_TS" "$DIR" 2>/dev/null
fi

if [ -f "$DIR/board.html" ]; then
  open "$DIR/board.html"
else
  osascript -e 'display notification "No ponytail board yet. Install the ponytail plugin and finish a task." with title "ClaudeBar"'
fi
