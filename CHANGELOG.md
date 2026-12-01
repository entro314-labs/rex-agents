# Changelog

## Unreleased

- Overview, jump key and floating panel across all sessions and hosts.
- `agent_new` starts Claude Code on a task in its own worktree, locally or on another host.
- `agent_handoff` continues a pane's work in a new agent.
- `agent_supervisor` answers agents' simple questions, dry run by default.
- `agent-wait.lua` waits for a pane to settle, with an exit code per outcome.
- `agent-watch.lua` posts desktop notifications on macOS and Linux; `install.sh` runs one per server.
- `install.sh` waits for a service to stop before starting it again; a second run could fail with `Bootstrap failed: 5` and leave the watcher off.
- `tab-labels.lua` names each shell tab after its project instead of its path; `install.sh` runs it for the local server.
- Removed the unit and smoke test scripts (`tests/`).
