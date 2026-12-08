<div align="center">

<img src="docs/images/icon.png" width="128" alt="Isla icon">

# Isla

**Your AI coding agents, living in your MacBook's notch.**

See who's working, get pinged the moment one needs you, and jump back in with one click.<br>
Free, open source, and everything stays on your Mac.

[![Release](https://img.shields.io/github/v/release/Feli2arias/isla?style=flat-square&color=ff7a59)](https://github.com/Feli2arias/isla/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Feli2arias/isla/total?style=flat-square&color=6ea8ff)](https://github.com/Feli2arias/isla/releases)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111?style=flat-square&logo=apple)](#install)
[![License: MIT](https://img.shields.io/badge/license-MIT-5ed6a8?style=flat-square)](LICENSE)

```bash
brew tap feli2arias/tap && brew trust feli2arias/tap && brew install --cask feli2arias/tap/isla
```

<img src="docs/images/demo.gif" width="760" alt="Isla in the notch: agents working, one needs you, then it finishes">

<sub>Works with Claude Code · Codex · Gemini CLI · OpenCode · Cursor CLI · Aider · Amp · Copilot CLI · Goose · Crush · Qwen Code · Droid</sub>

[English](README.md) · [Español](README.es.md)

</div>

## Why

- You run Claude Code in one tab, Codex in another and Gemini in a third. One of them has been sitting on a permission prompt for 20 minutes.
- Checking "is it done yet?" means switching windows and losing your focus.
- Your notch is doing nothing.

Isla turns the notch into a live view of every agent on your Mac. A little pixel mascot walks next to it while they work, waves when one needs you, and celebrates when they're done.

## Meet the crew

<p align="center"><img src="docs/images/mascots.png" width="720" alt="Chispa, Bit and Mochi in every mood: working, needs you, done and sleeping"></p>

**Chispa** follows Claude Code, **Bit** follows Codex and **Mochi** looks after every other agent. Each one has four moods: working, needs you, done and sleeping.

## Features

| | |
|---|---|
| ![Approve from the notch](docs/images/approve.png) | ![Answer from the notch](docs/images/question.png) |
| **Approve from the notch.** Allow, deny or "always this session" without hunting for the terminal. See the exact command or diff first. | **Answer its questions.** Claude's multiple-choice questions and plans, one click away. |
| ![Needs you](docs/images/needs-you.png) | ![Agent finished](docs/images/finished.png) |
| **Needs you.** When an agent stops on a permission prompt or a question, the notch turns yellow and the mascot waves. | **Done.** A quick heads-up when a turn finishes, with the project name. |
| ![Agents](docs/images/open.png) | ![Lyrics](docs/images/lyrics.png) |
| **What each one is doing.** *Editing AuthView.swift*, *Running npm test*, *Searching the web*… Click a session to jump to its exact tab (tmux, WezTerm, kitty, iTerm, Terminal, Ghostty). | **Music with synced lyrics**, from any app. Tap the cover for a big lyrics view. |

Plus:

- **Phone alerts** through [ntfy](https://ntfy.sh) (free, no account) when an agent finishes or needs you, by default only while you're away from the Mac.
- **Stays awake while they work.** No idle sleep while an agent is running, and an optional lid-closed mode.
- **Plan usage** for Claude and Codex (5-hour and weekly), with a heads-up at 80 % and 95 % and when they renew.
- **Real Liquid Glass**, an animated wallpaper and a matching **lock screen** with a mini player.
- **Shelf** for files, battery of your Mac and AirPods, and auto-lock when your iPhone walks away.

## Supported agents

| Agent | Working / idle | Current step | Needs you | Approve from the notch | Plan usage |
|---|:---:|:---:|:---:|:---:|:---:|
| Claude Code | ✓ | ✓ | ✓ | ✓ allow, deny, always, questions, plans | ✓ |
| Codex | ✓ | ✓ | ✓ | ✓ allow, deny, always this session | ✓ |
| OpenCode | ✓ | ✓¹ | ✓¹ | ✓¹ once, always, reject | |
| Gemini CLI, Grok Build (Cursor) | ✓ | ✓¹ | ✓¹ | | |
| Aider, Amp, Copilot CLI, Goose, Crush, Qwen Code, Droid | ✓ | | | | |

¹ After you connect the agent in **Settings → Connect agents**.

**Connect agents** adds Isla's hooks to each agent's own settings (`~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.gemini/settings.json`, `~/.cursor/hooks.json`, or an OpenCode plugin). Isla backs up each file first, never touches your other hooks, and removes everything with **Disconnect**. If Isla isn't running, your agents behave exactly as before. In Codex, run `/hooks` once and trust Isla's entries. To turn the hooks off for one shell, set `ISLA_SKIP_HOOKS=1`.

Without hooks, Claude Code and Codex are still followed through their local transcripts, and the rest through CPU activity. Missing yours? [Open an agent request](https://github.com/Feli2arias/isla/issues/new?title=Agent%20request%3A%20).

## Install

**Requirements:** macOS 26 (Tahoe). A notch is nice but optional: without one, Isla sits at the top of the screen.

**Homebrew** (recommended, opens without the security warning):

```bash
brew tap feli2arias/tap
brew trust feli2arias/tap
brew install --cask feli2arias/tap/isla
```

`brew trust` is only needed on Homebrew 7 and later, which asks before using third-party taps.

**Or download** `Isla-vX.Y.Z.zip` from [Releases](https://github.com/Feli2arias/isla/releases/latest), unzip it and move **Isla.app** to Applications.

> [!IMPORTANT]
> Isla is free and not notarized (that needs a paid Apple developer account). If you downloaded the zip, the first time macOS will block it: open **System Settings → Privacy & Security** and click **Open Anyway**, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/Isla.app
> ```

Isla speaks English and Spanish (Settings › General) and opens with your Mac from then on.

## Privacy

Isla reads your agents' **local** files and the list of running processes. No account, no analytics, and nothing about your code or prompts leaves your Mac. The only network requests are:

| What | Where | What's sent |
|---|---|---|
| Lyrics | [lrclib.net](https://lrclib.net) | song title, artist and album |
| Claude usage | `api.anthropic.com` | your existing Claude Code login (from the Keychain), same as Claude Code |
| Codex usage | the `codex` CLI on your Mac | nothing extra |
| Phone alerts (off by default) | [ntfy.sh](https://ntfy.sh) | "Claude finished", and the project name only if you turn that on |

Agent hooks never use the network: they talk to the Isla app over a private socket in `~/Library/Application Support/Isla/run`, readable only by your user.

`Isla --diagnose` prints what Isla can see, with names hidden unless you add `--verbose`.

## FAQ

**Does it slow my Mac down?** It checks the process list every 2 to 5 seconds and reads only the end of a transcript. The wallpaper pauses when it's hidden or on Low Power.

**How does it know an agent needs me?** Claude Code's session registry says so directly. For Codex, Isla spots a tool call that's waiting with no CPU activity. It's tuned to avoid false alarms.

**Why macOS 26 only?** Liquid Glass and a few new SwiftUI APIs.

**Is it on the App Store?** No. The lock-screen overlay and one glass tweak use undocumented macOS APIs. They're checked at runtime and turn themselves off if Apple changes them.

## Build from source

```bash
brew install xcodegen
./scripts/install.sh   # builds Release, installs to /Applications and opens it
swift test --package-path Packages/IslaCore
```

- `Isla/`: the SwiftUI + AppKit app (a borderless panel above the menu bar).
- `Packages/IslaCore/`: pure logic with tests (agent detection, transcripts, usage, lyrics timing).
- Adding an agent starts in `Packages/IslaCore/Sources/IslaCore/AgentClassifier.swift`.

Contributions are welcome. Open an issue first for anything big.

## Star history

<a href="https://star-history.com/#Feli2arias/isla&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=Feli2arias/isla&type=Date&theme=dark">
    <img alt="Star history" src="https://api.star-history.com/svg?repos=Feli2arias/isla&type=Date" width="600">
  </picture>
</a>

## Credits

Music via [mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) (BSD-3). Inspired by Boring Notch, Alcove, Atoll and CodexBar.

Isla is not affiliated with Anthropic, OpenAI, Google or any agent's maker. Product names are trademarks of their owners; Chispa, Bit and Mochi are Isla's own characters.

## License

[MIT](LICENSE)
