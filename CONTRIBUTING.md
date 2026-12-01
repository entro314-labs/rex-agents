# Contributing

Issues and pull requests are welcome. Rex is in beta, so please include your
`rex version` when reporting a problem.

## Style

- Lua 5.1, as Rex runs it.
- Rex API calls return `nil, err` instead of raising, so check them. `lib.call` raises with context.
- Update `docs/` and `CHANGELOG.md` with user-facing changes.
