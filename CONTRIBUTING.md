# Contributing to AgentDM

Thanks for helping out! Issues and pull requests are welcome in English or Korean (한국어도 환영합니다).

For anything larger than a small fix, open an issue first so we can agree on the approach.

## Build and run

You need an Apple Silicon Mac with macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). There is no Xcode project and there are no package dependencies.

```sh
./build.sh      # creates build/AgentDM.app
```

To keep a test build away from your real chats and settings, give it its own name, bundle ID and data folder:

```sh
APP_NAME=AgentDM-Dev BUNDLE_ID=dev.agentdm.dev ./build.sh
open -n --env AGENTDM_HOME=/tmp/agentdm-dev build/AgentDM-Dev.app
```

## Where things live

| Path | What it does |
| --- | --- |
| `Sources/main.swift` | App start, menus, the `chat.sh` command handler |
| `Sources/Views.swift` | Chat window, sidebar, messages, input box |
| `Sources/Store.swift` | Reading and writing chats |
| `Sources/Engine.swift` | Running Claude Code and Codex CLI |
| `Sources/Setup.swift`, `Soul.swift` | Setup wizard and bot character |
| `Sources/DiffView.swift`, `AtComplete.swift` | Diff cards, `@` autocomplete |
| `Sources/Dashboard.swift`, `dashboard/` | Jira dashboard (web view) |
| `Resources/<lang>.lproj/` | Translations and text templates |

Most code comments are in Korean. Comments in either language are fine.

## Text and translations

The English text in the code is also the translation key:

```swift
Text(L("New Chat"))
```

When you add or change text in the app, update every `Resources/<lang>.lproj/Localizable.strings` except English, which needs no entry. Dashboard text uses `t('…')` and `Dashboard.strings`. Then run:

```sh
./scripts/check-l10n.sh
```

It reports missing and unused translations, mismatched placeholders, and Korean text left in the code.

**To add a language**, copy `Resources/ko.lproj` to `Resources/<code>.lproj` and translate the files in it. The app picks up the new folder when you build.

## Screenshots and the demo GIF

Everything in `docs/images` is made from sample data, in a window that stays behind your other windows:

```sh
APP_NAME=AgentDM BUNDLE_ID=dev.agentdm.demo OUT_DIR=/tmp/agentdm-demo ./build.sh
scripts/demo/screenshots.sh /tmp/agentdm-demo/AgentDM.app /tmp/agentdm-demo/shots docs/images en
scripts/demo/record.sh /tmp/agentdm-demo/AgentDM.app /tmp/agentdm-demo/rec docs/images/demo.gif
```

You need `ffmpeg`, and your terminal needs Screen Recording permission. To change what the GIF shows, edit `scripts/demo/tour.txt`.

## Before you open a pull request

- `./build.sh` and `./scripts/check-l10n.sh` both succeed. CI runs the translation check too, then builds and verifies a DMG.
- If you changed the UI, include a screenshot, and check it in both light and dark appearance.
- Screenshots, logs and sample data contain no real names, email addresses, tokens or private chats.
- The app never asks for or stores passwords or tokens. Please keep it that way.
- Permission modes that skip every check stay off by default.

The app version lives only in `VERSION`; maintainers change it when they release. See [docs/release.md](docs/release.md).

By contributing, you agree that your work is released under the [MIT License](LICENSE).
