-- agent-supervisor.lua - answer agents' simple questions, leave the rest to you.
--
--   rex [-S HOST] do --all ~/.config/rex/scripts/agent-supervisor.lua [live=true] [host=LABEL]
--
-- When a pane reports `blocked` with kind=question, the supervisor captures
-- its screen and asks `claude -p` whether the question is simple enough to
-- answer from what's on screen. If so it types the answer and presses
-- Enter; otherwise it does nothing, and the notification watcher has
-- already told you.
--
-- Dry run by default: it logs the answer it would send. Pass live=true to
-- send. Before sending it re-reads the pane and sends only if the same
-- question is still pending.
--
-- It never touches kind=permission or kind=auth: approvals and logins are
-- always yours.

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local LIVE = rex.args.live == true
local HOST = rex.args.host or "local"
local LINES = 120

local PROMPT = [[
You supervise coding agents running in terminals. One of them stopped to ask
its user a question. Below is the end of its terminal screen.

Decide whether you can answer the question confidently from the screen
alone: the answer must be clearly implied by what is shown, low-risk, and
easy to change later. Anything involving deleting data, spending money,
security, credentials, pushing, deploying, or a judgment call about what
the user wants is NOT simple.

Reply with exactly one line and nothing else:
ANSWER: <the exact text to type, e.g. an option number like 1, or a short reply>
or
ESCALATE: <a few words on why the user should decide>

Agent's status message: %s

Terminal screen:
%s
]]

local handled = {} -- "block|updated_at" already handled

local function log(...)
  print(os.date("%H:%M:%S") .. "  [" .. HOST .. "] " .. table.concat({ ... }, " "))
  io.stdout:flush()
end

--- The pane's blocked/question record, or nil when it has moved on.
local function pending_question(session_id, block_id)
  for _, r in ipairs(lib.program_status(nil, session_id, block_id)) do
    if r.state == "blocked" and r.kind == "question" then
      return r
    end
  end
  return nil
end

local function handle(ctx, rec)
  local key = ctx.block_id .. "|" .. tostring(rec.updated_at)
  if handled[key] then
    return
  end
  handled[key] = true

  local screen = lib.capture(nil, ctx.session_id, ctx.block_id, LINES)
  local prompt = string.format(PROMPT, rec.msg or "(none)", screen)
  local r, err = rex.exec({ "claude", "-p", prompt }, { timeout = 180 })
  if r == nil or not r.ok then
    log("claude -p failed:", tostring(err or (r.timed_out and "timed out") or r.stderr))
    return
  end
  local verdict, text = lib.parse_supervisor_reply(r.stdout)
  if verdict ~= "answer" then
    log("escalate", ctx.block_id, "—", text)
    return
  end
  if not LIVE then
    log("would answer", ctx.block_id, "→", text)
    return
  end
  local still = pending_question(ctx.session_id, ctx.block_id)
  if still == nil or still.updated_at ~= rec.updated_at then
    log("skipped", ctx.block_id, "— question changed while thinking")
    return
  end
  lib.block_method(nil, ctx.session_id, ctx.block_id, "write", { data = text .. "\r" })
  log("answered", ctx.block_id, "→", text)
end

rex.on("terminal.program_status_changed", function(ctx, ev)
  local rec = ev.record or {}
  if rec.state == "blocked" and rec.kind == "question" then
    local ok, err = pcall(handle, ctx, rec)
    if not ok then
      log("error", ctx.block_id, tostring(err))
    end
  end
end)

rex.after(0, function()
  log(LIVE and "live: answering simple questions" or "dry run: logging answers only (live=true to send)")
end)
