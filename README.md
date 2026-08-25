# ClaudeBar ✳

**Claude Code on your MacBook's Touch Bar.**

When a Claude Code session is running in your terminal, the Touch Bar
switches into *Claude mode*:

```
┌─────┬────┬───────────────┬──────────┬────────────────────────────────────────────────────────────────┐
│ esc │ ✳  │ ▲ 41k ▼ 2.3k  │ 5h ▓▓░░  │  + ultrathink  + ultracode   /code-review  /simplify   ⚡   🎙  │
│     │    │               │ 7d ▓░░░  │                                                                │
└─────┴────┴───────────────┴──────────┴────────────────────────────────────────────────────────────────┘
```

Two families of buttons, one rule: **`+` adds to your prompt** (pastes the
keyword, coral, no Return — tap, tap, then type), **`/` runs a command**
(types it and presses Return).

When Claude asks for permission, the bar becomes the answer:

```
┌─────┬────┬──────────────────────────────┬────────────────────────────────┐
│ esc │ ✳  │ Claude needs your permission │ Allow Once │ Always Allow │ ✕  │
└─────┴────┴──────────────────────────────┴────────────────────────────────┘
```

And when Claude asks you a question in plan mode, the options come to you:

```
┌─────┬────┬────────────────────┬───────────────────────────────────────────┐
│ esc │ ✳  │ Which auth method? │  1 · OAuth │ 2 · API keys │ 3 · Magi… │ ⏎ │
└─────┴────┴────────────────────┴───────────────────────────────────────────┘
```

When the session ends (or you switch away from your terminal), the bar
goes back to normal.

## Features

- **Permission prompts on the bar** — Allow Once / Always Allow / Reject,
  one tap each. Reject maps to Escape, just like in the terminal.
- **Plan-mode questions on the bar** — when Claude asks you a question
  (the AskUserQuestion tool), the options appear as numbered buttons.
  Multi-select questions highlight what you've picked; ⏎ submits.
- **Usage bars** — the current 5-hour block (with a countdown to its
  reset) and the week, like `/usage`, computed from your transcripts and
  cached on disk so restarts don't rescan. Coral → amber → red as you
  approach the budget you set in config.
- **Voice** — a 🎤 at the far right (right where Siri used to live).
  Tap, talk, tap ⏹ — the transcription is typed into your terminal,
  via Apple's Speech framework.
- **Multi-pane aware** — every hook event is tagged with its session's
  tty, so with several Claude sessions split across one window, answers
  go to the pane that asked (tmux panes get `send-keys` directly; iTerm2
  and Terminal splits are selected first). Labels show which project is
  asking.
- **Prompt keywords** — coral `+` buttons paste `ultrathink` /
  `ultracode` into your input *without* submitting, so you tap-tap-type:
  `ultrathink ultracode fix the auth bug`. Configurable.
- **Skill shortcuts** — your most-used slash commands as buttons.
  Configure them in `~/.claudebar/config.json`.
- **Live usage** — `ctx` (current context size of the active session,
  compare with `/context`) and `out` (tokens generated across open
  sessions), straight from the session transcripts.
- **`⚡`** — types `claude --dangerously-skip-permissions` for
  you (without pressing Return — that part is on you, deliberately).
- **esc never leaves** — it's the only Esc this keyboard has, so it's
  always the leftmost button.
- **Works with the Claude desktop app too** — `com.anthropic.claudefordesktop`
  is in the default app list alongside the usual terminals.
- **A tiny Claude** — the ✳ starburst breathes while Claude is working
  and dims when everything is idle, so it doubles as an "is it still
  going?" light. That's the easter egg. Hi.

## Requirements

- A MacBook Pro with a Touch Bar (2016–2020 models), macOS 12+
- [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
- Xcode Command Line Tools (`xcode-select --install`) to build

## Install

```sh
git clone https://github.com/TouchMyBar/claudebar
cd claudebar
make install
```

The installer:

1. builds `ClaudeBar.app` and copies it to `~/Applications`
2. registers small [Claude Code hooks](https://docs.anthropic.com/en/docs/claude-code/hooks)
   in `~/.claude/settings.json` (merged carefully — your existing hooks
   are untouched)
3. writes a starter config to `~/.claudebar/config.json`

On first launch, macOS asks for **Accessibility** access. ClaudeBar needs
it to press keys in your terminal when you tap a button — that's all it's
used for. Approve it in System Settings → Privacy & Security →
Accessibility.

## How it works

```
claude (terminal) ──hooks──▶ claudebar-relay.sh ──unix socket──▶ ClaudeBar.app
                                                                     │
                                              NSTouchBar ◀───────────┤
                                              keystrokes ───────────▶ terminal
```

- Claude Code's official **hooks** fire on session start/end, permission
  notifications, and turn completion. A 10-line shell script relays the
  hook JSON to ClaudeBar over a unix socket. If ClaudeBar isn't running,
  the relay is a no-op — your sessions are never affected.
- The bar only takes over while a **terminal app is frontmost** *and* a
  session is alive. The list of terminal apps is configurable.
- Buttons work by sending **keystrokes** to the frontmost app
  (`1` = allow once, `2` = always allow, Escape = reject), because Claude
  Code's prompts are keyboard-driven.

### The fine print on APIs

The Touch Bar UI is built entirely with official AppKit `NSTouchBar` API.
There is one exception, clearly contained in
[`SystemModalTouchBar.swift`](Sources/ClaudeBar/SystemModalTouchBar.swift):
Apple never shipped a public way for a background app to present on the
Touch Bar, so we use the same two stable-since-10.14 AppKit class methods
every Touch Bar customizer (Pock, MTMR, …) uses. They're looked up at
runtime and ClaudeBar simply does nothing if they ever disappear.

## Configuration

`~/.claudebar/config.json` — every key is optional:

```json
{
  "prompts": ["ultrathink", "ultracode"],
  "skills": ["/code-review", "/simplify"],
  "showUsage": true,
  "showUsageBars": true,
  "fiveHourTokenBudget": 4000000,
  "weeklyTokenBudget": 85000000,
  "showVoiceButton": true,
  "offerSkipPermissions": true,
  "terminalBundleIDs": ["com.apple.Terminal", "com.googlecode.iterm2"]
}
```

Restart ClaudeBar after editing (menu bar ✳ → Quit, then reopen).

- **`prompts`** are paste buttons: tapping types the keyword plus a
  trailing space into your input, never pressing Return. `"prompts": []`
  hides the group. **`skills`** type the command and press Return —
  they run immediately.
- **Upgrading from v1**: existing configs keep working unchanged. Two
  new paste buttons appear by default — set `"prompts": []` if you
  don't want them.
- **Token budgets**: Anthropic doesn't publish the real rate-limit math,
  so the bars measure against these budgets. Run `/usage` in Claude Code,
  compare, and tune until 100% means 100%. Mind that the bars only see
  Claude Code activity on this Mac — usage from claude.ai or other
  devices counts against your real limit but is invisible here.

## Known quirks

- macOS draws a small ✕ at the left edge of any system-modal Touch Bar.
  Tapping it hides ClaudeBar until the next event brings it back.
- The Allow/Always Allow buttons press `1`/`2` in your terminal. If a
  particular prompt orders its options differently, glance at the screen
  before tapping — or just use the keyboard for that one.
- Usage counts tokens from the session transcript, including cache reads,
  so it climbs faster than "billed tokens" would. The 5h/7d bars exclude
  cache reads but are still an estimate, not your real rate limit.
- Question buttons press the option's number in the asking pane and ⏎
  presses Return. The highlight on the bar is ClaudeBar's own bookkeeping —
  it can't read the terminal's actual selection, so if you also use the
  keyboard, the two can drift for that one question.
- The 🎤 asks for Microphone and Speech Recognition permissions on first
  use. Pane selection in iTerm2/Terminal asks for the Automation
  permission; declining it just means answers go to the focused pane.
- Paste and skill buttons type into the **frontmost app** at the cursor —
  if a plain shell (not Claude) is focused, the text lands in the shell.
- If a permission prompt interrupts a dictation, the recording is
  cancelled (rather than typed into whatever happens to be focused).
- Roughly 5–6 buttons fit comfortably at the bar's width — beyond that,
  trailing items compress or clip.

## Uninstall

```sh
rm -rf ~/Applications/ClaudeBar.app ~/.claudebar
```

Then remove the `claudebar-relay.sh` entries from the `hooks` section of
`~/.claude/settings.json`.

## License

MIT — see [LICENSE](LICENSE).
