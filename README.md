# AgentDM

**DM your own AI coworker — a native macOS chat app for Claude Code and Codex CLI.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-lightgrey)

English · [한국어](README.ko.md)

![AgentDM demo: open a chat, read a thread, react with an emoji, split the view and autocomplete a skill with @](docs/images/demo.gif)

Give your bot a name, a face and a personality, then hand it work the way you'd message a teammate. Replies come from the `claude` or `codex` command already on your Mac, so there's no extra account or API key to set up. You only need one of the two.

## Highlights

- **Side-by-side chats** — ⌘-click to open chats as columns and follow several jobs at once
- **Slack-style threads and emoji reactions** — for you and for the bot
- **`@` autocomplete** — insert skills, agents and commands by name
- **One session per chat** — pick Claude Code or Codex CLI for each chat; it resumes where you left off
- **Code diff cards** — review changes in the chat, split or unified
- **Chat tree and archive** — nest sub-tasks under a parent chat and tuck away finished ones

There's also a usage bar and an optional Jira dashboard. See [all features](docs/features.md). The app is available in English and Korean.

## Install

### Requirements

- A Mac with **Apple Silicon**, running **macOS 14 or later**
- **Claude Code or Codex CLI**, installed and signed in. The setup wizard can point you to the official installers.
- Xcode Command Line Tools, if you build from source: `xcode-select --install`

### 1. Build from source (recommended)

```sh
git clone https://github.com/ryuyeon0403/AgentDM.git
cd AgentDM
./build.sh                                  # creates build/AgentDM.app
cp -R build/AgentDM.app /Applications/
open /Applications/AgentDM.app
```

The build is ad-hoc signed, so macOS may not let the app send notifications. Everything else works. If you have a signing certificate, pass it as `SIGN_ID="<certificate name>" ./build.sh`.

### 2. Download the DMG (not released yet)

Once a DMG appears on the [Releases](https://github.com/ryuyeon0403/AgentDM/releases) page, you can open it and drag AgentDM to Applications.

The DMG won't be notarized by Apple, so macOS will block it the first time you open it, and again after each update. To open it:

1. Open AgentDM once and dismiss the warning.
2. Go to **System Settings → Privacy & Security**.
3. Scroll down to the message about AgentDM, click **Open Anyway**, then confirm.

A Mac managed by your company may not allow this. If that's the case, or you'd rather not do it, build from source instead.

## First run

![Setup wizard: choosing a character](docs/images/setup-wizard.png)

A short wizard gets you to your first chat:

1. **Character** — name, what it calls you, personality and picture
2. **Engine** — checks Claude Code and Codex CLI; one is enough
3. **GitHub**, **Jira** and **more tools** — optional, skip whatever you don't need

You sign in through each tool's own flow. AgentDM never asks for or stores your passwords or tokens. Press **⌘,** to reopen the wizard.

## Your data and permissions

Chats, settings and the bot's character are plain files on your Mac:

```
~/Library/Application Support/AgentDM/
  config.json    settings: names, default engine, permissions, Jira
  bot/           the bot's home: SOUL.md (character), MEMORY.md (memory), skills/
  chats/         one .jsonl file per chat
```

Your messages go to whichever engine you picked, under that service's terms.

**Command permissions** (setup wizard → Engine, or `engine.commandAccess` in `config.json`). The app runs the engine without a terminal, so it can't stop and ask for approval: anything not allowed here is refused.

| Setting | Claude Code | Codex CLI |
| --- | --- | --- |
| **Allow everything** (default, `all`) | `--permission-mode bypassPermissions` | `danger-full-access` sandbox |
| **Allow file edits only** (`edits`) | `--permission-mode acceptEdits`; commands like `git fetch` are refused | `workspace-write` sandbox (bot home, chat folder and temp folders; no network) |
| **Refuse every time** (`none`) | `--permission-mode default`; read and search only | `read-only` sandbox |

With **Allow everything** the bot runs commands on this Mac with your account's permissions, without asking — the same as running `claude` or `codex` with all checks off. Pick a narrower setting if that's more than you want. Reading, searching and browsing the web are always allowed, and Codex never asks for approval.

## Roadmap

- **Workers** — let the bot run longer coding jobs in their own git worktree and report back in a thread
- **Ledger** — one place to see where every chat, worker and issue stands

Details are in the [roadmap](docs/roadmap.md).

## Contributing

Bug reports, ideas, translations and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building, testing and adding a language.

## License

[MIT](LICENSE). The app uses macOS system fonts and bundles none of its own.

## Trademarks

AgentDM is an independent project. It is not affiliated with or endorsed by Anthropic, OpenAI, Atlassian or Slack. Claude, Codex, Jira and Slack are trademarks of their respective owners.
