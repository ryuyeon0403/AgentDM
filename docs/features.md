# Features

[한국어](features.ko.md) · [README](../README.md)

AgentDM is a macOS app for working alongside your own character bot in a chat window. The bot answers through the Claude Code CLI (`claude`) or the Codex CLI (`codex`) on your Mac — either one is enough.

**Requirements:** an Apple Silicon Mac with macOS 14 or later, and either Claude Code or Codex CLI (installed and signed in).

All screenshots use sample data: a made-up project called "Moonlight Garden", a bot named Luna and a user named Mina. The app follows your system language (English or Korean). To change it, use **Language** in the app menu.

- [Side-by-side chats](#side-by-side-chats)
- [Thread replies](#thread-replies)
- [Emoji reactions](#emoji-reactions)
- [@ autocomplete for skills, agents and commands](#-autocomplete-for-skills-agents-and-commands)
- [Chat tree and archive](#chat-tree-and-archive)
- [Code diff view](#code-diff-view)
- [One session per chat (Claude Code or Codex CLI)](#one-session-per-chat-claude-code-or-codex-cli)
- [Usage bar (Claude · Codex)](#usage-bar-claude--codex)
- [First-run setup wizard](#first-run-setup-wizard)
- [Jira dashboard (optional)](#jira-dashboard-optional)
- [More](#more)

---

## Side-by-side chats

Open several chats as columns and see them all in one window. Each column has its own input box, so you can reply without switching chats.
Drag a divider to resize a column. Close a column with the ✕ in its header.

**How:** **⌘-click** a chat in the sidebar, or right-click it and choose **Open Beside**, to add a column. **⌘\\** switches between single-chat view and column view.

![Side-by-side columns](images/columns.png)

## Thread replies

Reply to a single message in its own thread. The main timeline shows only "N replies · last reply time", so long side discussions don't clutter the chat.
Threads open in a pane on the right. The bot can reply in a thread with `chat.sh post <KEY> "<text>" --thread <message id>`.

**How:** Hover over a message and click the **speech-bubble (reply in thread)** button, or click **N replies** under a message.

![Thread replies](images/thread.png)

## Emoji reactions

React to a message with 👍 ✅ 👀 ❤️ and more. Click the same emoji again to remove it.
The bot can react too, with `chat.sh react <KEY> <message id> <emoji>`. This is handy for a quick "got it" without a new message.

**How:** Hover over a message and pick an emoji from the bar at the top right. The 😊 button opens the full emoji picker.

![Emoji reactions](images/reactions.png)

## @ autocomplete for skills, agents and commands

Type `@` in the input box to get a list of skills, agents and commands you can use. The list is gathered from:
- bot skills in `bot/skills/`
- Claude's `~/.claude/skills`, `agents` and `commands`
- Codex's `~/.codex/skills`

**How:** Type `@` or click the **@** button. Keep typing to filter, use ↑↓ to choose, and press Enter or Tab to insert. Esc closes the list.

![@ autocomplete](images/at-complete.png)

## Chat tree and archive

Group chats under a parent chat to form a tree, for example one big task with a chat for each sub-task.
Click the `⌄ 2` badge on a parent to collapse or expand its children.
When a chat is done, **archive** it. It moves to "Archived" at the bottom of the list, and comes back on its own if a new message arrives.

**How:** Group with `chat.sh parent <KEY> <PARENT>` or `chat.sh new <KEY> "<title>" --parent <PARENT>`. To archive, hover over a row and click **✓**, or run `chat.sh archive <KEY>`. To restore, click ↩ or run `chat.sh unarchive <KEY>`.

![Chat tree and archived chats](images/chat-tree.png)

## Code diff view

When the bot posts a code change, it shows up as a diff card in the chat, with the file list, +/− counts and syntax colors.
Switch between **Split** and **Unified** views, or open the diff in a larger window.

**How:** For a commit, use `chat.sh post <KEY> "<note>" --diff <repo> <commit>`. For uncommitted changes, use `chat.sh post <KEY> "<note>" --diff-file <patch>`.

![Code diff](images/diff.png)

## One session per chat (Claude Code or Codex CLI)

Each chat is its own engine session. With Claude Code the app saves the first reply's `session_id` and continues with `claude --resume`; with Codex CLI it saves the `thread_id` and continues with `codex exec resume`. Either way the bot remembers what was said earlier in that chat.
The engine is chosen per chat: new chats start with the default engine, and you can switch from the menu next to New Chat or the engine menu in the chat header (each engine keeps its own session).
Replies stream into the chat as they are written (message by message for Codex CLI). Chats run independently, so you can have the bot working in several chats at once.
If the chat's engine is missing or not logged in, the chat shows a short explanation and an **Open Settings** button.

**How:** Type and press Enter. Press **⌘.** to stop a reply and **⌘N** for a new chat.

![Session per chat](images/claude-session.png)

## Usage bar (Claude · Codex)

The bottom of the window shows Claude and Codex usage as a bar and a percentage, with the time left until the usage window resets.
An engine that is not installed shows "not connected"; one that is not logged in or has no records shows "No usage data". Without Claude Code, the app does not launch it to read usage.

**How:** Usage loads automatically when the app opens. Click ↻ on the right to reload.

![Usage bar](images/usage-bar.png)

## First-run setup wizard

On first launch, a 5-step setup wizard opens:
1. Character: name, how it addresses you, personality, avatar
2. Connect an engine: Claude Code or Codex CLI, at least one (with both, pick a default; with neither, only install instructions are shown)
3. Connect GitHub (optional)
4. Connect Jira (optional)
5. More tools (optional)

Logins and tokens go through each tool's own official flow in Terminal. The app never asks for or stores tokens or passwords. The character is saved as `SOUL.md` and `avatar.png`, which you can edit later.

**How:** The wizard opens on first launch. Press **⌘,** (menu: **Setup Wizard…**) to open it again.

![Setup wizard](images/setup-wizard.png)

## Jira dashboard (optional)

A single window that sorts your Jira issues into To do / In progress / In review / Shipped. To-dos that have waited a long time get a red dot and the number of days.
Jira is read-only here. If you set deploy repositories in the config, each issue also gets a deploy-stage badge (develop / final / master).

**How:** Open it with **⌘D** or `chat.sh dashboard open`. Click ↻ or run `chat.sh dashboard refresh` to reload. Connect Jira in step 4 of the wizard.

![Jira dashboard](images/jira-dashboard.png)

## More

- **Images:** Send images with the `+` button in the input box, or paste them. The bot posts images with `chat.sh post … --image <file>`.
- **Progress indicator:** When the bot runs `chat.sh status <KEY> working "<text>"`, an animated bot icon appears on the chat's row (hover to see the text), and a "typing" line appears above the input box. It turns off when the bot posts.
- **Workers panel:** The panel at the bottom left lists workers that are busy right now. Set them by hand with `chat.sh workers set "<title>"`.
- **Search and appearance:** Use the search box above the list to find chats. The ◐ button switches between light, dark and system appearance.
- **`chat.sh` chat tool:** The bot and you use the same commands to post, react, archive, rename and delete chats (deleted chats go to a trash folder). Run `chat.sh` with no arguments to see every command.

---

AgentDM is not affiliated with or endorsed by Anthropic, OpenAI, Atlassian or Slack. Product names are trademarks of their respective owners.
