# Several machines

Run a Rex server on each machine and connect them, for example over Tailscale. See
Rex's [Remote Access](https://www.superlogical.com/rex/docs/linux/remote-access)
guide. Rex trusts callers based on how they connect, so never expose a server on a
network you don't control.

## Setup

`rex hosts` isn't synced, so add the other machines on each one, then install there:

```sh
rex hosts add build https://build.example.ts.net
rex -S build ls          # check the connection
./install.sh
```

Agents can then run on a machine that stays on while your laptop sleeps.

## What crosses machines

| Feature | Behavior |
| --- | --- |
| `agents`, panel | Cover every host. A host that can't be reached is reported, not dropped. |
| `agent_next` | Focuses a remote pane on its host, but the app has no action to open another host's session. The result has `shown: false` and says where the pane is. |
| `agent_new host=`, `agent_handoff host=` | Run that host's copy of the action, so git, files and `claude` are the ones on that machine. `dir=` is a path there. |
| Notifications | Each machine runs one watcher per server and notifies on its own desktop, so with watchers on two machines you get each event on both. |
| Supervisor | One pane per server. `claude -p` runs on the machine showing the tab. |

## When a machine is offline

Overview rows for that host disappear and it's listed as unreachable, which can
take up to Rex's connection timeout. Watchers for it exit and retry every 30 seconds.

## Server

On Linux, keep the server running across logouts with `rex.service`. See Rex's
[Server Modes](https://www.superlogical.com/rex/docs/linux/server-modes).
