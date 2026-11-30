# Command reference

Actions run with `rex do NAME [key=value ...]`. Add `--json` for JSON output and
`-s SESSION` to choose the session.

## `agents`

Lists every pane holding a status record, on this server and every server in
`rex hosts`, most urgent first (blocked, error, done, working, idle), and oldest
first within a state.

Returns `{ agents, unreachable }`. Each row has `state`, `kind`, `app`, `msg`,
`updated_at`, `session`, `session_id`, `window`, `window_id`, `pane`, `block_id`,
and `host` (absent for this server). `unreachable` lists servers that couldn't
be read.

## `agent_next`

Focuses the most urgent pane that is blocked, failed, or finished, other than the
current one. A finished or failed pane you already jumped to is skipped until it
reports again. Blocked panes are never skipped.

Returns `{ target, shown }`. `shown` is false when the pane is on another host.

## `agents_panel`

Opens the floating overview in the active window, or closes it if open. It redraws
every 2 seconds, and immediately on status changes from this server.

## `agent_new`

| Argument | Description |
| --- | --- |
| `task` | Required. The first message to the agent. |
| `host` | A label from `rex hosts`. Default: this server. |
| `session` | Session label, ID, or ID suffix. Default: the current session; on another host, its first session, or a new `agents` session if it has none. |
| `dir` | Folder to start in. Default: the current pane's folder, else home. A path on the target host. |
| `worktree` | `false` starts in `dir` itself. Default: a worktree when `dir` is in a git repo. |
| `focus` | `false` opens the tab in the background. |

Worktrees come from `claude --worktree`, at `.claude/worktrees/<slug>` inside the
repo, on branch `worktree-<slug>`.

Returns `session_id`, `window_id`, `block_id`, `cwd`, `branch`, and `host`.

## `agent_handoff`

| Argument | Description |
| --- | --- |
| `block` | The pane to continue. Default: the focused pane. Required with `host`. |
| `session` | The pane's session. Default: the current session. Required with `host`. |
| `host` | The host the pane is on. The new agent runs there too. |
| `note` | Extra instructions for the new agent. |
| `focus` | `false` opens the tab in the background. |

Returns `mode`: `fork` when the pane runs Claude Code (its conversation is forked
with `--resume --fork-session`), or `transcript` otherwise (the last 5000 lines of
screen and scrollback go in a temporary file the new agent is told to read).

## `agent_supervisor`

Opens a tab with one supervisor pane per server. `live=true` lets it type answers;
without it, it only logs them. See [Supervisor](supervisor.md).

## `scripts/agent-wait.lua`

```sh
rex do ~/.config/rex/scripts/agent-wait.lua -s SESSION -b BLOCK [timeout=SECONDS] [next=true]
```

Prints the final state and message.

| Exit code | Meaning |
| --- | --- |
| 0 | done or idle |
| 2 | blocked, waiting for the user |
| 3 | error |
| 4 | the program exited or the pane closed |
| 64 | usage error |
| 124 | timeout |

A pane already at rest returns at once. `next=true` ignores the current state and
waits for the next one; use it right after sending an agent a new prompt, while
its previous `done` still stands.

`idle` ends a wait only after the pane was seen `working`, because Claude Code
reports `idle` while starting up. On a pane that stays idle, pass `timeout=`.

## `scripts/agent-watch.lua`

```sh
rex [-S HOST] do --all ~/.config/rex/scripts/agent-watch.lua [host=LABEL] [dry=true]
```

Posts a notification when a record turns blocked, error, or done, and prints it.
`host=` names the server in the notification. `dry=true` only prints.

Repeats of the same state and message are ignored, and a pane notifies a given
state at most once every 5 seconds. `install.sh` runs one per server:

| Platform | Service | Log |
| --- | --- | --- |
| macOS | LaunchAgents `local.rex-agent-watch[.HOST]` | `~/Library/Logs/rex-agent-watch[.HOST].log` |
| Linux | systemd user units `rex-agent-watch[.HOST].service` | `journalctl --user -u UNIT` |

## `scripts/tab-labels.lua`

```sh
rex --autostart=false do --all ~/.config/rex/scripts/tab-labels.lua [dry=true]
```

Rex shows an unnamed shell tab as the program and its directory, and the sidebar
cuts a long path off before the folder name. This labels the tab with the project
instead, and prints each change. `dry=true` only prints.

| Where the shell is | Label |
| --- | --- |
| The root of a git repository | The repository's folder, `shipline` |
| Inside a repository | The folder and the path inside it, `shipline/apps/web` |
| Outside a repository | The directory's own name, or `~` for the home directory |

- A tab you named, or one another script named, is never touched. Remove the
  name and the tab is labelled again.
- While the foreground program shows a title of its own, as Claude Code and
  editors do, the label is removed so Rex shows that title.
- In a tab with several panes the focused pane decides, from that pane's next
  directory, program or title change.
- A floating panel never names the tab it is opened over.
- A repository inside a folder that isn't one is named for the repository:
  `frontend`, not `work/frontend`.

git runs on the machine running the script, so run it against the local server
only. `install.sh` does, as one service per machine:

| Platform | Service | Log |
| --- | --- | --- |
| macOS | LaunchAgent `local.rex-tab-labels` | `~/Library/Logs/rex-tab-labels.log` |
| Linux | systemd user unit `rex-tab-labels.service` | `journalctl --user -u rex-tab-labels` |
