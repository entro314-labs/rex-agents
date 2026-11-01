#!/usr/bin/env bash
# Live smoke test of the agent actions and scripts against the running Rex
# server. Creates a throwaway session "agent-smoke" with a fake agent that
# emits OSC 7501 reports on command, exercises everything, then cleans up.
#
#   tests/smoke.sh                 fake agent only, no Claude Code
#   tests/smoke.sh --with-claude   also the supervisor and transcript handoff (uses Claude)
#   SMOKE_TRUSTED_REPO=PATH tests/smoke.sh --with-claude
#                                  also agent_new end to end and fork handoff, in a
#                                  throwaway worktree of a repo Claude already trusts
set -euo pipefail

DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
WITH_CLAUDE=${1:-}
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

created=$(rex new agent-smoke --json -- sh -c '
  while IFS= read -r s; do printf "\033]7501;state=%s:app=fake:msg=%s\033\\" "$s" "$(printf "fake %s" "$s" | base64)"; done')
SID=$(jq -r .session_id <<<"$created")
BID=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$created")
tmp=$(mktemp -d)
cleanup() {
  [[ -n "${WATCH_PID:-}" ]] && kill "$WATCH_PID" 2>/dev/null || true
  [[ -n "${SUP_PID:-}" ]] && kill "$SUP_PID" 2>/dev/null || true
  [[ -n "${LIVE_PID:-}" ]] && kill "$LIVE_PID" 2>/dev/null || true
  rex kill "$SID" >/dev/null 2>&1 || true
  if [[ -n "${WT:-}" ]]; then
    git -C "$REPO" worktree unlock "$WT" 2>/dev/null || true
    git -C "$REPO" worktree remove --force "$WT" || echo "cleanup: couldn't remove $WT" >&2
    git -C "$REPO" branch -qD "$WB" || echo "cleanup: couldn't delete branch $WB" >&2
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

report() { rex send -s "$SID" -b "$BID" "$1" && rex send-key -s "$SID" -b "$BID" enter; }

# Watcher in dry mode, recording what it would notify.
rex do --all "$DIR/scripts/agent-watch.lua" dry=true >"$tmp/watch.log" 2>&1 &
WATCH_PID=$!
sleep 1

report working
sleep 0.5
state=$(rex do agents --json | jq -r --arg b "$BID" '.agents[] | select(.block_id == $b) | .state')
[[ "$state" == working ]] && ok "agents lists fake pane as working" || bad "agents state=$state"

# wait returns 2 when the pane turns blocked.
( sleep 1; report blocked ) &
out=$(rex do "$DIR/scripts/agent-wait.lua" -s "$SID" -b "$BID" timeout=10) && code=0 || code=$?
[[ $code == 2 && "$out" == blocked* ]] && ok "wait exits 2 on blocked" || bad "wait code=$code out=$out"

# agent_next skips the focused pane, so focus a second pane first; then the
# blocked fake outranks every done pane elsewhere and the jump stays in this
# session (no app switch, no focus change in real sessions).
rex split -s "$SID" -b "$BID" --json -- sleep 600 >/dev/null
target=$(rex do agent_next -s "$SID" --json | jq -r .target.block_id)
[[ "$target" == "$BID" ]] && ok "agent_next targets blocked pane" || bad "agent_next target=$target"

# Already resting: returns immediately with its state.
out=$(rex do "$DIR/scripts/agent-wait.lua" -s "$SID" -b "$BID" timeout=5) && code=0 || code=$?
[[ $code == 2 ]] && ok "wait returns current resting state" || bad "wait-resting code=$code"

# next=true ignores the standing record and waits for the next settle.
( sleep 1; report working; sleep 1; report done ) &
out=$(rex do "$DIR/scripts/agent-wait.lua" -s "$SID" -b "$BID" timeout=10 next=true) && code=0 || code=$?
[[ $code == 0 && "$out" == done* ]] && ok "wait next=true exits 0 on done" || bad "wait-next code=$code out=$out"

# idle doesn't end a wait until the pane has been working (Claude Code reports
# idle while starting up).
report idle
( sleep 1; report working; sleep 1; report idle ) &
out=$(rex do "$DIR/scripts/agent-wait.lua" -s "$SID" -b "$BID" timeout=10) && code=0 || code=$?
[[ $code == 0 && "$out" == idle* ]] && ok "wait ignores startup idle, ends on idle after working" || bad "wait-idle code=$code out=$out"

out=$(rex do "$DIR/scripts/agent-wait.lua" -s "$SID" -b "$BID" timeout=1 next=true) && code=0 || code=$?
[[ $code == 124 ]] && ok "wait times out with 124" || bad "wait-timeout code=$code"

report error
sleep 1
grep -q 'fake needs you' "$tmp/watch.log" && ok "watch notified blocked" || bad "watch missed blocked"
grep -q $'fake finished' "$tmp/watch.log" && ok "watch notified done" || bad "watch missed done"
grep -q $'fake failed' "$tmp/watch.log" && ok "watch notified error" || bad "watch missed error"
[[ $(grep -c 'agent-smoke' "$tmp/watch.log") -ge 3 ]] && ok "watch names the session" || bad "watch subtitle: $(cat "$tmp/watch.log")"

# Overview panel: opens as a floating layer, renders the fake pane, closes.
open=$(rex do agents_panel -s "$SID" --json | jq -r .open)
sleep 3
PANEL=$(rex api call -s "$SID" session.view | jq -r '[.windows[].layers[] | select(.kind != "tiled") | .blocks[] | select(.label == "agents-panel") | .block_id][0]')
screen=$(rex capture -s "$SID" -b "$PANEL" --trim 2>/dev/null || true)
[[ "$open" == true && "$screen" == *Agents* && "$screen" == *agent-smoke* ]] && ok "panel opens and lists agents" || bad "panel open=$open screen=$screen"
closed=$(rex do agents_panel -s "$SID" --json | jq -r .open)
left=$(rex api call -s "$SID" session.view | jq '[.windows[].layers[] | select(.kind != "tiled")] | length')
[[ "$closed" == false && "$left" == 0 ]] && ok "panel toggles closed" || bad "panel close=$closed layers=$left"

# Supervisor tab: one pane per server, each starting in dry-run mode.
sup=$(rex do agent_supervisor -s "$SID" --json | jq -r .window_id)
sleep 4
want=$(( $(rex hosts --json | jq '.hosts | length') + 1 ))
got=0
for b in $(rex api call -s "$SID" session.list_blocks | jq -r --arg w "$sup" '.blocks[] | select(.window_id == $w) | .block_id'); do
  rex capture -s "$SID" -b "$b" --trim | grep -q 'dry run' && got=$((got + 1))
done
[[ "$got" == "$want" ]] && ok "supervisor tab has a dry-run pane per server ($got)" || bad "supervisor panes dry-run=$got want=$want"
rex window close -s "$SID" "$sup" >/dev/null

if [[ "$WITH_CLAUDE" == --with-claude ]]; then
  # Supervisor live: the answer is typed into the pane that asked.
  ans="$tmp/answer"
  rex do --all "$DIR/scripts/agent-supervisor.lua" live=true host=smoke >"$tmp/live.log" 2>&1 &
  LIVE_PID=$!
  sleep 1
  rex split -s "$SID" -b "$BID" --json -- sh -c 'echo "Tests passed. Proceed to write the summary file? [1] yes [2] no"; printf "\033]7501;state=blocked:kind=question:app=fake:msg=%s\033\\" "$(printf "Proceed?" | base64)"; read -r a; printf "%s" "$a" > "$1"; sleep 60' sh "$ans" >/dev/null
  for _ in $(seq 1 60); do [[ -s "$ans" ]] && break; sleep 2; done
  kill "$LIVE_PID" 2>/dev/null || true
  [[ -s "$ans" ]] && ok "supervisor live typed the answer: $(cat "$ans")" || bad "supervisor live: $(cat "$tmp/live.log")"

  # Supervisor (dry run): a question it can see the answer to gets a verdict logged.
  # The supervisor listens first; the question pane asks once it starts.
  rex do --all "$DIR/scripts/agent-supervisor.lua" host=smoke >"$tmp/sup.log" 2>&1 &
  SUP_PID=$!
  sleep 1
  rex split -s "$SID" -b "$BID" --json -- sh -c 'echo "Tests passed. Proceed to write the summary file? [1] yes [2] no"; printf "\033]7501;state=blocked:kind=question:app=fake:msg=%s\033\\" "$(printf "Proceed?" | base64)"; sleep 600' >/dev/null
  for _ in $(seq 1 60); do grep -qE 'would answer|escalate' "$tmp/sup.log" && break; sleep 2; done
  kill "$SUP_PID" 2>/dev/null || true
  grep -qE 'would answer|escalate' "$tmp/sup.log" && ok "supervisor logged a verdict: $(grep -E 'would answer|escalate' "$tmp/sup.log" | head -1 | cut -c1-90)" || bad "supervisor: $(cat "$tmp/sup.log")"

  # Handoff of a plain shell pane: transcript mode.
  res=$(rex do agent_handoff -s "$SID" session="$SID" block="$BID" focus=false --json)
  hb=$(jq -r .block_id <<<"$res")
  sleep 3
  fg=$(rex block call -s "$SID" -b "$hb" process | jq -r '.foreground.argv0')
  [[ $(jq -r .mode <<<"$res") == transcript && "$fg" == claude ]] && ok "handoff starts claude with transcript" || bad "handoff: $res fg=$fg"

  # agent_new and fork handoff need a repo Claude Code already trusts: in any
  # other folder Claude stops at its trust prompt, which is yours to answer.
  if [[ -z "${SMOKE_TRUSTED_REPO:-}" ]]; then
    echo "skip agent_new end to end and fork handoff: set SMOKE_TRUSTED_REPO to a trusted git repo"
  else
    REPO="$SMOKE_TRUSTED_REPO"
    res=$(rex do agent_new -s "$SID" task="Reply with just OK $$" dir="$REPO" focus=false --json)
    nb=$(jq -r .block_id <<<"$res"); WT=$(jq -r .cwd <<<"$res"); WB=$(jq -r .branch <<<"$res")
    out=$(rex do "$DIR/scripts/agent-wait.lua" -s "$SID" -b "$nb" timeout=120) && code=0 || code=$?
    fgcwd=$(rex block call -s "$SID" -b "$nb" process | jq -r .foreground.cwd)
    [[ $code == 0 && "$out" == done* && "$fgcwd" == "$WT" ]] && ok "agent_new ran the task in its worktree: $out" || bad "agent_new code=$code out=$out cwd=$fgcwd want=$WT"

    res=$(rex do agent_handoff -s "$SID" session="$SID" block="$nb" focus=false --json)
    [[ $(jq -r .mode <<<"$res") == fork ]] && ok "handoff forks a Claude session" || bad "handoff fork: $res"
  fi
fi

exit $fail
