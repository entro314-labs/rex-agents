#!/usr/bin/env bash
# Live test of the cross-host paths, from this machine against another Rex
# server in `rex hosts`. Creates a throwaway session on that host.
#
#   tests/cross-host.sh HOST
#   REMOTE_TRUSTED_REPO=PATH tests/cross-host.sh HOST
#       also agent_new host= and agent_handoff host= with real Claude Code, in a
#       throwaway worktree of a repo Claude already trusts on HOST
set -euo pipefail

HOST=${1:?usage: cross-host.sh HOST}
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

created=$(rex -S "$HOST" new cross-host-test --json -- sh -c '
  printf "\033]7501;state=blocked:kind=question:app=fake:msg=%s\033\\" "$(printf "remote question" | base64)"; sleep 600')
SID=$(jq -r .session_id <<<"$created")
BID=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$created")
cleanup() {
  rex -S "$HOST" kill "$SID" >/dev/null 2>&1 || true
  if [[ -n "${WT:-}" ]]; then
    # The worktree is on the other machine; this test has no shell there.
    echo "left on $HOST, remove with: git -C $REMOTE_TRUSTED_REPO worktree remove --force $WT && git -C $REMOTE_TRUSTED_REPO branch -D $WB"
  fi
}
trap cleanup EXIT
sleep 1

rows=$(rex do agents --json)
state=$(jq -r --arg b "$BID" --arg h "$HOST" '.agents[] | select(.block_id == $b and .host == $h) | .state' <<<"$rows")
[[ "$state" == blocked ]] && ok "overview lists the remote pane" || bad "overview state=$state: $(jq -c .unreachable <<<"$rows")"

res=$(rex do agent_next --json)
[[ $(jq -r .target.block_id <<<"$res") == "$BID" && $(jq -r .target.host <<<"$res") == "$HOST" && $(jq -r .shown <<<"$res") == false ]] \
  && ok "agent_next targets the remote pane, reports it wasn't shown" || bad "agent_next: $res"
focused=$(rex -S "$HOST" api call -s "$SID" session.view | jq -r '.windows[0].focused_block_id')
[[ "$focused" == "$BID" ]] && ok "agent_next focused it on the host" || bad "focused=$focused"

screen=$(rex -S "$HOST" capture -s "$SID" -b "$BID" --trim >/dev/null 2>&1 && echo readable || echo no)
[[ "$screen" == readable ]] && ok "remote capture works" || bad "remote capture"

if [[ -n "${REMOTE_TRUSTED_REPO:-}" ]]; then
  res=$(rex do agent_new host="$HOST" session="$SID" task="Reply with just OK $$" dir="$REMOTE_TRUSTED_REPO" focus=false --json)
  nb=$(jq -r .block_id <<<"$res"); WT=$(jq -r .cwd <<<"$res"); WB=$(jq -r .branch <<<"$res")
  [[ $(jq -r .host <<<"$res") == "$HOST" ]] && ok "agent_new host= ran there" || bad "agent_new: $res"
  out=$(rex -S "$HOST" do "$HOME/.config/rex/scripts/agent-wait.lua" -s "$SID" -b "$nb" timeout=120) && code=0 || code=$?
  cwd=$(rex -S "$HOST" block call -s "$SID" -b "$nb" process | jq -r .foreground.cwd)
  [[ $code == 0 && "$out" == done* && "$cwd" == "$WT" ]] && ok "remote agent finished in its worktree: $out" || bad "remote agent code=$code out=$out cwd=$cwd want=$WT"
  res=$(rex do agent_handoff host="$HOST" session="$SID" block="$nb" focus=false --json)
  [[ $(jq -r .mode <<<"$res") == fork ]] && ok "agent_handoff host= forks the remote Claude session" || bad "handoff: $res"
fi

exit $fail
