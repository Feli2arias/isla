# Isla

**A notch for people who work with AI agents.** Isla turns the MacBook notch into a live view of your Claude Code and Codex sessions: who is working, what they're doing right now, and the moment one of them needs you. Plus music with synced lyrics, an animated wallpaper and a lock screen that match, all native and free.

[Español](README.es.md)

![Isla open](docs/images/open.png)

<p align="center"><img src="docs/images/mascots.gif" width="340" alt="Chispa and Bit, Isla's mascots"></p>

## For agent people

- **Who's working.** A little mascot walks next to the notch while an agent works: **Chispa** for Claude Code, **Bit** for Codex.
- **"Needs you."** When an agent stops on a permission prompt or asks you a question, the notch turns yellow and the mascot waves. No more coming back to find it's been waiting for 20 minutes.
- **What it's doing now.** Each session shows its current step: *Editing AppState.swift*, *Running npm test*, *Searching the web*…
- **Jump to it.** Click a session (or the alert) and Isla brings its window to the front: Terminal, Ghostty, iTerm, VS Code, Cursor, T3 Code…
- **Phone alerts.** Optional push notifications through [ntfy](https://ntfy.sh) (free, no account) when an agent finishes or needs you, by default only while you're away from the Mac.
- **Stays awake while they work.** The Mac won't idle-sleep while an agent is running. A lid-closed mode keeps it working with the lid shut (asks for your password each time, turns itself off on low battery).
- **Plan usage.** Claude and Codex 5-hour and weekly limits, with a heads-up at 80% and 95% and when they renew.

## And it looks good

- **Music** from any app, with controls and **synced lyrics**; tap the cover for a big lyrics view.
- **Themes** that paint everything at once (the Music theme takes the colors of the album art).
- **Real Liquid Glass** (`NSGlassEffectView`) on the open notch and settings.
- **Animated wallpaper**: a slow mesh gradient on every screen, paused when hidden or on Low Power.
- **Lock screen**: the same colors, a clock and a mini player; tap the cover for big lyrics.
- **Shelf**: drop files on the notch, drag them out or AirDrop them later.
- Battery of the Mac and AirPods, auto-lock when your iPhone or Watch walks away, and colored borders on the active window.

| | |
|---|---|
| ![Needs you](docs/images/needs-you.png) | ![Agent finished](docs/images/finished.png) |
| ![Lyrics](docs/images/lyrics.png) | ![Lock screen](docs/images/lock.png) |

## Install

**Requirements:** macOS 26 (Tahoe) on a Mac with a notch. Without a notch, Isla still sits at the top of the screen.

1. Download `Isla-vX.Y.Z.zip` from [Releases](../../releases/latest) and unzip it.
2. Move **Isla.app** to Applications.
3. The first time, **right-click → Open** (Isla is free and not notarized: notarizing needs a paid Apple developer account). If macOS still refuses, run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Isla.app
   ```

Isla opens with your Mac from then on (you can turn that off in Settings). It speaks English and Spanish; pick one in Settings › General.

### Build from source

```bash
brew install xcodegen
./scripts/install.sh   # builds Release, installs to /Applications and opens it
```

Tests for the core logic: `swift test --package-path Packages/IslaCore`.

## Privacy

Isla reads your agents' **local** transcripts (`~/.claude`, `~/.codex`) to know what they're doing. Nothing about your code or prompts leaves your Mac. The only network requests are:

| What | Where | What's sent |
|---|---|---|
| Lyrics | [lrclib.net](https://lrclib.net) | song title, artist and album |
| Claude usage | `api.anthropic.com` | your existing Claude Code login (from the Keychain), same as Claude Code |
| Codex usage | the `codex` CLI on your Mac | nothing extra |
| Phone alerts (off by default) | [ntfy.sh](https://ntfy.sh) | "Claude finished", and the project name only if you turn that on |

`Isla --diagnose` prints what Isla can see, with names hidden unless you add `--verbose`.

## Good to know

- **Private APIs.** The lock-screen overlay and one glass tweak use undocumented macOS APIs. They're checked at runtime and turn themselves off if Apple changes them; you can also disable the lock screen in Settings. This is also why Isla can't be on the App Store.
- **Agent detection** reads Claude Code's and Codex's transcripts. "Needs you" is a best guess for permission prompts (the transcripts don't record them), tuned to avoid false alarms.
- Isla is not affiliated with Anthropic or OpenAI. Claude and Codex are trademarks of their owners; Chispa and Bit are Isla's own characters.

## How it's built

- `Isla/`: the SwiftUI + AppKit app (a borderless panel above the menu bar).
- `Packages/IslaCore/`: pure logic with tests (transcript parsing, usage, lyrics timing…).
- Project generated with XcodeGen (`project.yml`); ad-hoc signed.
- Music via [mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) (BSD-3). Inspired by Alcove, Boring Notch, Atoll and CodexBar.

Contributions are welcome: open an issue first for anything big.

## License

[MIT](LICENSE)
