# Deckhand

A menu bar app that lists your Claude Code sessions, sorts them into projects, keeps notes and estimates cost.

An unofficial project, not affiliated with or endorsed by Anthropic.

![Deckhand sorting sessions into projects, then by cost](docs/demo.gif)

<img src="docs/menu.png" width="330" alt="The menu bar panel: agent hours per human hour, cost today by model, and recent sessions">

Pictures show sample data. [Full-size window](docs/manager.png).

## Install

Paste this into Claude Code:

```text
Install Deckhand, a Mac menu bar app, from https://github.com/ritch/deckhand
Read install.sh in that repo first and tell me in one or two sentences what it does.
If it looks safe, run it, then tell me where to find the app.
```

Claude reads the installer before running it, and asks for your permission as usual. Paste it again to update.

Needs macOS 14 or later, on Apple silicon or Intel. Deckhand appears in the menu bar, not the Dock.

### From Terminal

```bash
curl -fsSL https://raw.githubusercontent.com/ritch/deckhand/main/install.sh | bash
```

The app isn't notarized by Apple, so a copy downloaded with a browser is blocked when you open it. Use the prompt or the command, or build it yourself.

### Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/ritch/deckhand.git
cd deckhand
./build.sh
open Deckhand.app
```

## Your data

Deckhand reads Claude Code's files and the Claude desktop app's session list. It never changes them and sends nothing over the network.
Its own data is in `~/Library/Application Support/Deckhand/deckhand.sqlite`. That file holds session titles, the start of each session's first prompt, folder paths and your notes, so don't share it.

Costs are API list prices from `Pricing.swift`. On a usage-based seat they track your spend before credits; on a subscription they are not your bill. Add new models there; unknown ones are reported, not guessed.

## Development

- Check the core: `swift run -c release deckhand-check`
- Compare against real transcripts: `swift run -c release deckhand-check ~/.claude/projects`
- Build a release: `./release.sh`, then upload `dist/Deckhand.zip` to a new GitHub release

`Transcript.swift` is the only code that knows the transcript format, which Claude Code may change in any release.

## Agent hours per human hour

- **Agent hours:** time each agent and subagent spent working, added up, so 5 agents for 1 hour is 5 hours. Waiting for you or for another agent doesn't count, and one step counts for at most 10 minutes.
- **Human hours:** stretches where your messages, in any session, are at most 15 minutes apart. Each stretch starts 5 minutes before its first message. Work away from Claude Code isn't seen.

The rules are constants in `Activity.swift`. The 10-minute cap is applied as transcripts are read, so changing it affects new activity only.

## Opening sessions

- **Open** shows the session in the Claude desktop app through `claude://resume?session=<id>`. Anthropic doesn't document that link, so an app update can break it. The code is in `DesktopApp.swift`.
- **Terminal** and **Fork** run `claude --resume` in iTerm or Terminal.

## Spending by model

The window shows spending by model whenever no single session is selected: for all sessions, a project, a search, or the sessions you selected. Click a model to list the sessions that used it in the chosen period.

## License

MIT. See [LICENSE](LICENSE).
