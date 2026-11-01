# Sharing sessions

Two people see the same sessions only by connecting to the same account's server.
Each viewer scrolls independently.

**Rex has no passwords. Anyone let in can run anything as that account.** Share only
with people you'd give a shell.

## With a Linux login server

Run Rex's [login server](https://www.superlogical.com/rex/docs/linux/login-server)
behind Tailscale, and list who may use the account in `/etc/rex/accounts.jsonc`:

```jsonc
{
  "version": 1,
  "accounts": {
    "you": { "principals": ["tailscale:you@example.com", "peer:1000", "tailscale:guest@example.com"] },
  },
  "defaults": {
    "tailscale:you@example.com": "you",
    "tailscale:guest@example.com": "you",
  },
}
```

Replace `peer:1000` with your user ID (`id -u`), then apply the change without
dropping connections:

```sh
sudo systemctl reload rex-login-server.service
```

Your personal server stays the same server, so existing sessions carry on.

The guest adds your server with `rex hosts add`, or **Add Remote Host…** in the app.
To see who's connected, run `rex client ls`.

## Giving guests less

To keep guests out of your own account, create a dedicated Linux account, list it in
the accounts file, and run the agents you want to share there. Install rex-agents in
that account too.
