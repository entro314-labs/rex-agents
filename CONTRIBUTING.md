# Contributing

Issues and pull requests are welcome. Rex is in beta, so please include your
`rex version` when reporting a problem.

## Tests

The tests run against your live Rex server and need `jq`. They use the files
installed in `~/.config/rex`, so run `./install.sh --no-watch` first.

```sh
rex do tests/unit.lua        # pure helpers
tests/smoke.sh               # throwaway session with a fake agent, no Claude usage
```

These also use Claude Code, on your account:

```sh
tests/smoke.sh --with-claude                               # supervisor and transcript handoff
SMOKE_TRUSTED_REPO=PATH tests/smoke.sh --with-claude       # adds agent_new and fork handoff
```

`SMOKE_TRUSTED_REPO` must be a clean git repo Claude Code already trusts. The test
makes a throwaway worktree and branch there, and removes them.

Against another server in `rex hosts`, with rex-agents installed on it:

```sh
tests/cross-host.sh HOST
REMOTE_TRUSTED_REPO=PATH tests/cross-host.sh HOST          # adds agent_new and handoff there
```

With `REMOTE_TRUSTED_REPO`, the worktree on the other machine is left in place and the
test prints the command to remove it.

`agent_next` may move focus in your own sessions: a test's fake blocked pane normally
outranks them, but run the tests when that won't disturb you.

## Style

- Lua 5.1, as Rex runs it.
- Rex API calls return `nil, err` instead of raising, so check them. `lib.call` raises with context.
- Update `docs/` and `CHANGELOG.md` with user-facing changes.
