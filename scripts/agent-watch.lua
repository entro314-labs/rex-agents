-- agent-watch.lua - desktop notifications when an agent pane needs you.
--
--   rex [-S HOST] do --all ~/.config/rex/scripts/agent-watch.lua [host=LABEL] [dry=true]
--
-- Listens for OSC 7501 status reports in every session of one server and
-- posts a notification when a record turns blocked, error, or done. A
-- script hears only the server it connects to, so run one per host (with
-- -S); `host=` names it in the notification. Notifications go through
-- osascript on macOS and notify-send on Linux, on the machine running the
-- script. Each notification is also printed, which is all dry=true does.
--
-- Rex already marks unfocused tabs and sessions with status glyphs, so this
-- only covers the case Rex doesn't: you're in another app.
--
-- Repeats of the same state and message are ignored, and a pane notifies a
-- given state at most once per MIN_GAP seconds, as the protocol asks of
-- anything a record causes outside the terminal. A change to a different
-- state always notifies, so a quick blocked -> done isn't lost.

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local MIN_GAP = 5
local dry = rex.args.dry == true
local HOST = rex.args.host

local HEADLINE = { blocked = "needs you", error = "failed", done = "finished" }
local KIND = { permission = "approval", question = "an answer", auth = "a login" }

local last_sig = {} -- "block|record id" -> "state|msg"
local last_sent = {} -- "block|state" -> os.time() of its last notification

local IS_MAC = (rex.exec({ "uname" }) or {}).stdout == "Darwin\n"

--- "host › session › tab" for the notification subtitle.
local function where(session_id, block_id)
  lib.attach(nil, session_id)
  local view = lib.call(nil, "session.view", { session_id = session_id })
  local prefix = HOST and (HOST .. " › ") or ""
  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block_id then
          return prefix .. (view.label or session_id) .. " › " .. (w.label or w.window_id)
        end
      end
    end
  end
  return prefix .. (view.label or session_id)
end

local function notify(title, subtitle, body, urgent)
  print(table.concat({ os.date("%H:%M:%S"), title, subtitle, body }, "\t"))
  io.stdout:flush()
  if dry then
    return
  end
  local argv
  if IS_MAC then
    argv = {
      "osascript",
      "-e", "on run argv",
      "-e", urgent
        and "display notification (item 3 of argv) with title (item 1 of argv) subtitle (item 2 of argv) sound name \"Glass\""
        or "display notification (item 3 of argv) with title (item 1 of argv) subtitle (item 2 of argv)",
      "-e", "end run",
      title, subtitle, body,
    }
  else
    argv = { "notify-send", "--app-name=Rex", "--urgency=" .. (urgent and "critical" or "normal"), title, subtitle .. "\n" .. body }
  end
  local r, err = rex.exec(argv, { timeout = 10 })
  if r == nil or not r.ok then
    rex.log("error", argv[1] .. ": " .. tostring(err or r.stderr))
  end
end

rex.on("terminal.program_status_changed", function(ctx, ev)
  local rec = ev.record or {}
  local key = ctx.block_id .. "|" .. (ev.id or "")
  local sig = (rec.state or "") .. "|" .. (rec.msg or "")
  if last_sig[key] == sig then
    return
  end
  last_sig[key] = sig
  if HEADLINE[rec.state] == nil then
    return
  end
  local now = os.time()
  local gap_key = ctx.block_id .. "|" .. rec.state
  if last_sent[gap_key] ~= nil and now - last_sent[gap_key] < MIN_GAP then
    return
  end
  last_sent[gap_key] = now

  local app = rec.effective_app or rec.app or "program"
  local title = app .. " " .. HEADLINE[rec.state]
  if rec.state == "blocked" and KIND[rec.kind] then
    title = app .. " needs " .. KIND[rec.kind]
  end
  notify(title, where(ctx.session_id, ctx.block_id), rec.msg or "", rec.state == "blocked")
end)

rex.on("block_closed", function(_, ev)
  local prefix = ev.block_id .. "|"
  for _, map in ipairs({ last_sig, last_sent }) do
    for key in pairs(map) do
      if key:sub(1, #prefix) == prefix then
        map[key] = nil
      end
    end
  end
end)
