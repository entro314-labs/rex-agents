# rex-agents

Tools for running many coding agents in [Rex](https://www.superlogical.com/rex),
on one machine or several. Built only on Rex's Lua API and the
[Program Status Protocol (OSC 7501)](https://www.superlogical.com/rex/docs/build/program-status).

Claude Code reports OSC 7501 natively, so its panes work with no setup. Any
other program that emits the sequence shows up in the overview too. Starting
agents (`agent_new`, `agent_handoff`) and the supervisor use Claude Code.

This is a community project, not affiliated with Superlogical or Anthropic.

## Features

| Tool | What it does |
| --- | --- |
| `agents` | Lists every pane reporting a status, across all sessions and hosts, most urgent first. |
| `agent_next` | Jumps to the next pane that is blocked, failed, or finished. |
| `agents_panel` | Toggles a floating, live overview. |
| `agent_new` | Opens a tab running Claude Code on a task, in its own git worktree. |
| `agent_handoff` | Starts a new agent that continues another pane's work. |
| `agent_supervisor` | Answers agents' simple questions and leaves the rest to you. Dry run by default. |
| `agent-wait.lua` | Blocks until a pane stops working, with an exit code per outcome. |
| `agent-watch.lua` | Posts desktop notifications when a pane needs you. |
| `tab-labels.lua` | Names each shell tab after its project instead of its path. |

## Requirements

- Rex with API revision 9 or later (check with `rex version`)
- `jq`
- [Claude Code](https://docs.claude.com/en/docs/claude-code/overview) for `agent_new`, `agent_handoff` and the supervisor
- `notify-send` on Linux for notifications

## Install

```sh
git clone <this repository> rex-agents
cd rex-agents
./install.sh              # --no-watch skips the background services
```

The installer copies the files to `~/.config/rex/` (honoring `XDG_CONFIG_HOME`),
adds `require("agents")` and two key bindings to `init.lua`, reloads the config,
and starts the notification watchers and the tab labeller. Run it on every machine you use, and again
after adding a host. To change the bindings, see [`init.example.lua`](init.example.lua).

On macOS, notifications are sent by `osascript`. If none appear, allow
notifications for **Script Editor** in System Settings › Notifications.

## Usage

| Key | Action |
| --- | --- |
| <kbd>Cmd</kbd>+<kbd>Shift</kbd>+<kbd>J</kbd> | `agent_next` |
| <kbd>Cmd</kbd>+<kbd>Shift</kbd>+<kbd>O</kbd> | `agents_panel` |

Every action is also in the command palette under **Agents**, and on the CLI:

```sh
# Readable overview
rex do agents --json | jq -r '.agents[] | [.state, (.host // "local"), .session, .window, (.msg // "")] | @tsv' | column -t -s $'\t'

# Start an agent in a worktree of the current repo
rex do agent_new task="Add a --dry-run flag"

# Continue the focused pane's work in a new agent
rex do agent_handoff note="Focus on the failing test"

# Start an agent, then wait for it
res=$(rex do agent_new task="Add a --dry-run flag" focus=false --json)
rex do ~/.config/rex/scripts/agent-wait.lua \
  -s "$(jq -r .session_id <<<"$res")" -b "$(jq -r .block_id <<<"$res")" timeout=1800
```

Your own long commands can appear in the overview too, using the shell function
from the protocol spec:

```sh
status() { printf '\e]7501;state=%s:msg=%s\e\\' "$1" "$(printf '%s' "$2" | base64 | tr -d '\n')"; }
status working "Running tests"; npm test && status done "Tests passed" || status error "Tests failed"
```

## Documentation

- [Command reference](docs/commands.md): every action, script, argument and exit code
- [Several machines](docs/multi-host.md): hosts, remote agents, what crosses machines
- [Supervisor](docs/supervisor.md): how it decides, its safeguards, going live
- [Sharing sessions](docs/sharing.md): letting another person watch or steer
- [Architecture](docs/architecture.md): how it works and why
- [Contributing](CONTRIBUTING.md): reporting problems and code style

## Limitations

- Rex is in beta and its API may change.
- In a folder Claude Code doesn't trust yet, a new agent waits at the trust prompt,
  reports no status, and so isn't in the overview. Accept the prompt once per repo.
- Clicking a notification doesn't focus the pane. Use the jump key.
- `agent_next` can't open another host's session in the app. See [Several machines](docs/multi-host.md).
- `agent_next` remembers reviewed panes only until `rex config reload` or a server restart.

## License

[MIT](LICENSE)
