# Roadmap

[한국어](roadmap.ko.md) · [README](../README.md)

**Today:** a self-contained chat app with Claude Code and Codex CLI engines, one session per chat, a setup wizard, and an English and Korean UI.

These are design notes, not promises. Names and formats may change.

## Workers: run long coding jobs in their own folder

When the bot takes on a long coding job, it should run in a worker that is separate from the chat session.

- **Start:** the bot runs `chat.sh worker start <KEY> --repo <path> --title "<title>" --prompt-file <file>`. The app creates a worktree with `git worktree add <data folder>/workers/<id> -b <branchPrefix><KEY>` and starts the engine inside it. This reuses the engine layer, with a `cwd` added to `EngineRequest`.
- **State:** `workers/<id>/state.json` holds `{id, key, title, repo, branch, pid, state: running|done|failed|stopped, startedAt, sessionId}`. It fills the workers card in the sidebar, which is set by hand today with `chat.sh workers set`.
- **Report:** when a worker finishes, its summary is posted to a thread in that chat, with the diff attached through the existing `--diff-file` path.
- **Safety:** a limit on simultaneous workers (2 by default), only repositories allowed in the config, no writes outside the worktree under the default permission mode, and buttons to stop and remove a worker.

## Ledger: see where everything stands

One list that ties together chats, workers and Jira issues.

- **Storage:** `<data folder>/ledger.jsonl`, one line per change: `{id, kind: chat|worker|jira|note, key, title, state, links[], updatedAt}`. It is append-only; the last line for an id is its current state.
- **Writing:** the app records new chats and worker starts and finishes. The bot uses `chat.sh ledger set <id> <state> "<note>"`.
- **Viewing:** a Ledger tab in the dashboard window, grouped by state, highlighting items that have been stuck for a while.

## Smaller items

- Permission presets in the setup wizard (read-only, allow edits, custom) and a screen for editing the allowed tools.
- Notifications without a developer certificate: document a workaround, or ship a signed build.
- The usage bar reads Claude's `/usage` through a hidden terminal. Clean up any leftover child process when the app quits.
