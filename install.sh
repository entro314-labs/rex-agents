#!/usr/bin/env bash
# Installs rex-agents into Rex's config directory and sets up the
# notification watcher: one background service per server (this one plus
# each in `rex hosts`), as LaunchAgents on macOS and systemd user services
# on Linux. Run it on every machine, after adding your hosts; run it again
# after `rex hosts add` to watch the new host.
#
#   ./install.sh              install everything
#   ./install.sh --no-watch   skip the watcher services
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
DEST="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
MAC_REX="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
REX=$(command -v rex || true)
[[ -z "$REX" && -x "$MAC_REX" ]] && REX="$MAC_REX"
[[ -n "$REX" ]] || { echo "rex not found on PATH or in the Rex app bundle" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }

mkdir -p "$DEST/scripts"
cp "$SRC/agents.lua" "$SRC/agents_lib.lua" "$DEST/"
cp "$SRC/scripts/"*.lua "$DEST/scripts/"
echo "copied actions and scripts to $DEST"

if ! grep -qs 'require("agents")' "$DEST/init.lua"; then
  {
    printf '\nrequire("agents")\n'
    printf 'rex.bind("cmd+shift+j", "agent_next")\n'
    printf 'rex.bind("cmd+shift+o", "agents_panel")\n'
  } >>"$DEST/init.lua"
  echo "added require(\"agents\") and key bindings to $DEST/init.lua"
fi
"$REX" config reload

[[ "${1:-}" == --no-watch ]] && exit 0

install_mac() { # label-suffix, then the rex arguments that pick the server
  local name=$1 label="local.rex-agent-watch$1" plist log server=""
  shift
  plist="$HOME/Library/LaunchAgents/$label.plist"
  log="$HOME/Library/Logs/rex-agent-watch$name.log"
  for a in "$@"; do server+="    <string>$a</string>"$'\n'; done
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
  cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$REX</string>
$server    <string>--autostart=false</string>
    <string>do</string>
    <string>--all</string>
    <string>$DEST/scripts/agent-watch.lua</string>
    <string>host=${HOST_LABEL:-local}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <!-- rex do exits when the server stops or is unreachable; retry, not in a tight loop. -->
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>30</integer>
  <key>StandardOutPath</key>
  <string>$log</string>
  <key>StandardErrorPath</key>
  <string>$log</string>
</dict>
</plist>
PLIST
  # Reinstall: unload the previous copy first. Not loaded yet is the only
  # expected failure, so check for it instead of ignoring every error.
  if launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1; then
    launchctl bootout "gui/$(id -u)/$label"
    # bootout returns before the service is gone, and bootstrap fails until it is.
    for _ in {1..50}; do
      launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1 || break
      sleep 0.1
    done
  fi
  launchctl bootstrap "gui/$(id -u)" "$plist"
  echo "watcher running: $label (log: $log)"
}

install_linux() { # label-suffix, then the rex arguments that pick the server
  local name=$1 unit="rex-agent-watch$1.service" dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  shift
  mkdir -p "$dir"
  cat >"$dir/$unit" <<UNIT
[Unit]
Description=Rex agent notifications (${HOST_LABEL:-local})
After=rex.service

[Service]
ExecStart=$REX $* --autostart=false do --all $DEST/scripts/agent-watch.lua host=${HOST_LABEL:-local}
# rex do exits when the server stops or is unreachable; retry, not in a tight loop.
Restart=always
RestartSec=30

[Install]
WantedBy=default.target
UNIT
  systemctl --user daemon-reload
  systemctl --user enable --now "$unit" >/dev/null
  systemctl --user restart "$unit"
  echo "watcher running: $unit (log: journalctl --user -u $unit)"
}

case "$(uname)" in
  Darwin) install_watch=install_mac ;;
  Linux) install_watch=install_linux ;;
  *) echo "no watcher service for $(uname); run scripts/agent-watch.lua yourself"; exit 0 ;;
esac

HOST_LABEL=local "$install_watch" ""
while IFS= read -r label; do
  HOST_LABEL=$label "$install_watch" ".$label" -S "$label"
done < <("$REX" hosts --json | jq -r '.hosts[].host.label')