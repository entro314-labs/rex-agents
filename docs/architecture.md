# Architecture

## Layout

| Path | Role |
| --- | --- |
| `agents.lua` | The actions, loaded by `init.lua`. |
| `agents_lib.lua` | Helpers shared by actions and scripts. |
| `scripts/` | Long-running or cross-host code, run with `rex do`. |
| `install.sh` | Copies files, edits `init.lua`, sets up watchers. |
| `tests/` | Unit and live tests. |

## Status

Programs report state with OSC 7501, and Rex keeps the records per terminal.
`agents_lib.lua` reads them with the `program_status` block method and picks each
pane's most urgent record.

## Constraints that shaped the design

**`rex.on` only works in `rex do` scripts.** So the waiter, watcher and supervisor
are scripts, not actions. They subscribe before reading current state, so no
transition is missed.

**A script hears only the server it connects to.** `rex.server(label)` offers calls
but not events, so anything event-driven runs once per server, with `rex -S HOST do`.

**A config action can only reach servers its calling client is connected to,** and a
plain CLI call is connected to none. So cross-host actions shell out to the `rex`
CLI, which connects to `rex hosts` itself. On macOS the CLI is inside the app bundle
and not on the server's `PATH`; since the server is that same binary, the action
finds it as the parent of a command it starts.

**`rex.exec` runs where the Lua runs.** A script run with `rex -S HOST do` executes
commands on your machine, not on `HOST`. So remote `agent_new` runs the action in
the remote server's config, and rex-agents must be installed on every host.

**A connection must attach to a session before calling into it,** or calls fail with
"stream is not attached".

## Claude Code behaviors it relies on

- **Full-screen UI.** Claude Code runs on the alternate screen, so a pane's scrollback
  is only what's visible. Handoff therefore forks the conversation. It finds the
  session ID in `~/.claude/sessions/<pid>.json`, which is an internal file of Claude
  Code and may change; handoff then falls back to transcript mode.
- **Startup `idle`.** It reports `idle` before beginning its first task, so
  `agent-wait` ignores `idle` until it has seen `working`.
- **No `idle` after `done`.** `done` records stay, so `agent_next` tracks what you've
  already jumped to.
- **Folder trust.** A worktree outside a trusted repo stops at the trust prompt without
  reporting a status. `claude --worktree` creates it inside the repo, which inherits
  the trust. rex-agents never accepts that prompt for you.
- **Question prompts.** `AskUserQuestion` reports `kind=question`, and typing an option
  number plus Enter answers it.
