-- agent-wait.lua - block until an agent pane stops working.
--
--   rex do ~/.config/rex/scripts/agent-wait.lua -s SESSION -b BLOCK [timeout=SECONDS] [next=true]
--
-- Prints the final state (and its message, tab-separated) and exits with:
--   0  done or idle      2  blocked (needs the user)     3  error
--   4  gone (the pane's program exited or the pane closed)
--   124 timeout          64 usage
--
-- By default a pane that already rests (done, blocked, ...) returns at once.
-- next=true ignores the current state and waits for the next settled report,
-- for use right after sending the agent a new prompt, while its previous
-- `done` record is still standing.
--
-- A pane with no records yet (an agent that hasn't reported) is waited on;
-- one whose records disappear after a report has stopped working, so it
-- counts as idle.
--
-- `idle` ends the wait only after the pane was seen `working`: Claude Code
-- reports idle while starting up, before it begins its first task. So on a
-- pane that is idle and stays idle, this waits; pass timeout=.

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local EXIT = { done = 0, idle = 0, blocked = 2, error = 3 }

local session_id = rex.session_id
local block_id = rex.args.block or rex.block_id
if session_id == nil or block_id == nil then
  io.stderr:write("usage: rex do agent-wait.lua -s SESSION -b BLOCK [timeout=S] [next=true]\n")
  rex.stop(64)
end

local seen_report = false
local was_working = false
local armed = rex.args.next ~= true

local function finish(state, msg)
  print(msg and (state .. "\t" .. msg) or state)
  io.stdout:flush()
  rex.stop(EXIT[state] or 4)
end

local function settle()
  local rec = lib.pick_record(lib.program_status(nil, session_id, block_id))
  if rec == nil then
    if seen_report then
      finish("idle")
    end
    return
  end
  seen_report = true
  if rec.state == "working" then
    was_working = true
  elseif rec.state ~= "idle" or was_working then
    finish(rec.state, rec.msg)
  end
end

local function on_status(ctx)
  if ctx.block_id == block_id then
    armed = true
    settle()
  end
end

-- Subscribe before reading the current state so no transition falls between.
rex.on("terminal.program_status_changed", on_status)
rex.on("terminal.program_status_removed", on_status)
rex.on("terminal.child_exited", function(ctx)
  if ctx.block_id == block_id then
    finish("gone")
  end
end)
rex.on("block_closed", function(_, ev)
  if ev.block_id == block_id then
    finish("gone")
  end
end)

if rex.args.timeout ~= nil then
  rex.after(tonumber(rex.args.timeout), function()
    print("timeout")
    io.stdout:flush()
    rex.stop(124)
  end)
end

rex.after(0, function()
  if armed then
    settle()
  end
end)
