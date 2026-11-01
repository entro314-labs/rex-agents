# Supervisor

The supervisor answers agents' simple questions, so that a trivial question doesn't
stop an agent while you're away.

```sh
rex do agent_supervisor             # dry run: logs what it would answer
rex do agent_supervisor live=true   # types the answers
```

## How it decides

When a pane reports `blocked` with `kind=question`, the supervisor:

1. Captures the last 120 lines of the pane.
2. Sends them to `claude -p`, asking for one line: `ANSWER: <text>` or `ESCALATE: <reason>`.
3. Logs the verdict.
4. In live mode, re-reads the pane and types the answer plus Enter.

## Safeguards

- It only acts on `kind=question`. `permission` and `auth` are never touched.
- Only a single well-formed `ANSWER:` line is ever typed. Anything else escalates.
- The prompt excludes deleting data, spending money, security, credentials, pushing,
  deploying, and judgment calls about what you want.
- If the question changed while it was thinking, it sends nothing.
- It handles each question once.

These reduce risk but don't remove it: the decision comes from a model reading
terminal output, and that output can contain text written by anyone. Read the
dry-run log for a while before using `live=true`, and don't run live on agents
working with untrusted content.

## Cost

Each question makes one `claude -p` call on your default model.

## Escalations

An escalation is only logged, because the notification watcher has already told you
the agent is blocked. Without watchers, keep the supervisor tab in view.
