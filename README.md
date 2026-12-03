# ClaudeBar ✳

**Claude Code on your MacBook's Touch Bar.**

A Claude pet (the real Claude spark) lives permanently next to your
Control Strip, over every app. It breathes while idle, spins while Claude
works, wiggles when Claude needs you, and hops with a green badge when
Claude finishes.

Tap the pet, or type `claude` in your terminal, and the Claude bar takes
over the whole Touch Bar:

```
┌────┬─────────┬──────────────────┬──────────────────────┬─────────────────────────────────────────────────┐
│ ✳  │ working │ 7d ██████████ 96% │ 3   ▟█▙ →  (roaming)  │ /ponytail-audit ▦ board ↺ reset ☾ night ‹swipe› │
│    │ 1m 05s  │ 5h ████████░░ 83% │                      │                                                 │
└────┴─────────┴──────────────────┴──────────────────────┴─────────────────────────────────────────────────┘
```

Tap the pet in the bar to collapse it back to the Control Strip. Tap
Clawd to see every Claude session and what each one is doing; tap one to
jump to its terminal tab. Swipe either button row to scroll it.

```
┌────┬─────────┬─────────────────────────────────────────────────┬───────────────────────┐
│ ✳  │ 3 ▟█▙   │ ✳ claudebar · editing TouchBarController.swift · 3s │ ✓ OpenBot · done 10:26 │ ‹swipe›
└────┴─────────┴─────────────────────────────────────────────────┴───────────────────────┘
```

And when Claude asks for permission, the bar becomes the answer:

```
┌────┬──────────────────────────────┬────────────┬──────────────┬────────┐
│ ✳  │ Claude needs your permission │ Allow Once │ Always Allow │ Reject │
└────┴──────────────────────────────┴────────────┴──────────────┴────────┘
```

When the session ends (or you switch away from your terminal), the bar
goes back to normal.

## Features

- **Live detail while Claude works.** The main bar just says
  `working 1m 05s`; Clawd's session list shows each session's current
  action, time and tool count (`editing AppDelegate.swift`,
  `$ Run tests`, `agent: review diff`), from a `PreToolUse` hook.
- **Clawd and your sessions.** Clawd, the Claude Code mascot, sits on the
  bar with a count of live sessions. He blinks, walks in place while
  Claude works, and hops when it's done. While Claude is quiet he wanders
  the open space on the bar and hops now and then. Tap him for the session list: every open session, idle ones
  included (a process scan every 20 seconds finds sessions that haven't
  sent a hook event yet). Tap a session to
  select its exact tab in Terminal.app or iTerm2, matched by tty (other
  terminals just come forward). The first jump asks for Automation access.
- **`↺ reset`** runs `/limit-reset`, Claude Code's command for using an
  available limit reset. Claude Code asks you to confirm before spending it.
- **`☾ night`** sends your overnight-run prompt (`nightPrompt` in the config).
- **A permanent Claude pet** next to the Control Strip, with a mood that
  tracks what Claude is doing across all your sessions. Launches at login.
- **Done notifications.** The status reads `✓ done 9:41 PM · 3m 12s`
  when a turn ends, and you get a macOS notification if you're not
  looking at your terminal.
- **Your plan limits**, stacked like claude-hud: weekly on top, 5-hour
  below, each with a small bar. Green, then orange at 75%, red at 90%
  (see *Limits* below).
- **`▦ board`** rebuilds and opens the ponytail plugin's
  band task board from its CSV ledgers.
- **Buttons find your terminal.** Tap a typing button from another app and
  ClaudeBar brings your last terminal forward first.
- **Permission prompts on the bar** — Allow Once / Always Allow / Reject,
  one tap each. Reject maps to Escape, just like in the terminal.
- **Skill shortcuts** — your most-used slash commands as buttons.
  Configure them in `~/.claudebar/config.json`.
- **Live usage** — a running token counter for the active session,
  straight from the session transcript.
- **`⚡ skip perms`** — types `claude --dangerously-skip-permissions` for
  you (without pressing Return — that part is on you, deliberately).
- **Works with the Claude desktop app too** — `com.anthropic.claudefordesktop`
  is in the default app list alongside the usual terminals.
- **A tiny Claude** — the ✳ starburst breathes on the bar while Claude
  works. That's the easter egg. Hi.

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

## Limits

Claude Code only hands your rate limits to the status line command, so a
status line script has to save them where ClaudeBar can read them. Point
`limitsFile` in the config at a JSON file shaped like:

```json
{"five_hour": 13, "seven_day": 87, "at": "2026-11-30T03:57:20.685Z"}
```

A status line script can write it from its stdin, e.g. in Node:

```js
const l = JSON.parse(stdin).rate_limits
fs.writeFileSync(file, JSON.stringify({ five_hour: l?.five_hour?.used_percentage,
  seven_day: l?.seven_day?.used_percentage, at: new Date().toISOString() }))
```

Readings older than their window show `–`, since that window already reset.

## Configuration

`~/.claudebar/config.json` — every key is optional:

```json
{
  "skills": ["/ponytail-audit"],
  "showUsage": false,
  "limitsFile": "~/.claude/plugins/claude-hud/weekly-usage.json",
  "nightPrompt": "I'm going to sleep. Start the overnight run protocol from my CLAUDE.md for the work we just planned.",
  "offerSkipPermissions": true,
  "terminalBundleIDs": ["com.apple.Terminal", "com.googlecode.iterm2"]
}
```

Restart ClaudeBar after editing (menu bar ✳ → Quit, then reopen).

## Known quirks

- The pet sits next to the Control Strip, so keep the Touch Bar set to
  show the Control Strip (System Settings → Keyboard → Touch Bar Settings).
- After an update, macOS may ask for Accessibility access again, because
  the ad-hoc signature changed.
- The Allow/Always Allow buttons press `1`/`2` in your terminal. If a
  particular prompt orders its options differently, glance at the screen
  before tapping — or just use the keyboard for that one.
- Usage counts tokens from the session transcript, including cache reads,
  so it climbs faster than "billed tokens" would.

## Uninstall

```sh
rm -rf ~/Applications/ClaudeBar.app ~/.claudebar
```

Then remove the `claudebar-relay.sh` entries from the `hooks` section of
`~/.claude/settings.json`.

## Development

`make check` runs the self-checks for limits parsing, status text and tool
descriptions.

The Claude name and logo, and Clawd, are trademarks of Anthropic. The spark path comes
from [Simple Icons](https://simpleicons.org).

## License

MIT — see [LICENSE](LICENSE).
