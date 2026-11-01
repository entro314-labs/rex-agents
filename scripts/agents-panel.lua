-- agents-panel.lua - live overview of every agent pane on every host.
--
--   rex do ~/.config/rex/scripts/agents-panel.lua [every=2]
--
-- Opened in a floating layer by the agents_panel action; runs until the
-- panel is closed. Redraws every `every` seconds, and right away when a
-- program on this server reports a new status.

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local EVERY = tonumber(rex.args.every) or 2
local GLYPH = { blocked = "\27[1;31m!", error = "\27[31m✗", done = "\27[32m✓", working = "\27[33m…", idle = "\27[2m·" }
local RESET = "\27[0m"

--- Display width of a string, counting UTF-8 characters, not bytes.
local function width(s)
  local _, n = s:gsub("[^\128-\191]", "")
  return n
end

--- Cuts `s` to `n` display characters.
local function cut(s, n)
  if width(s) <= n then
    return s
  end
  local out, count = {}, 0
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if count >= n - 1 then
      break
    end
    out[#out + 1] = ch
    count = count + 1
  end
  return table.concat(out) .. "…"
end

local function columns()
  local r = rex.block.call(lib.TERMINAL, "size", {})
  return (r and r.columns) or 80
end

local function draw()
  local ok, rows, unreachable = pcall(lib.scan)
  local cols = columns()
  local out = { "\27[H\27[2J\27[1mAgents\27[0m  " .. os.date("%H:%M:%S") }
  if not ok then
    out[#out + 1] = "\27[31m" .. cut(tostring(rows), cols) .. RESET
  else
    for _, r in ipairs(rows) do
      local where = (r.host and (r.host .. " › ") or "") .. (r.session or "?") .. " › " .. (r.window or "?")
      out[#out + 1] = (GLYPH[r.state] or "?") .. " " .. cut(r.state, 7) .. RESET .. "  " .. cut(where, cols - 11)
      if r.msg ~= nil and r.msg ~= "" then
        out[#out + 1] = "   \27[2m" .. cut(r.msg, cols - 4) .. RESET
      end
    end
    if #rows == 0 then
      out[#out + 1] = "\27[2mno panes report a status\27[0m"
    end
    for _, u in ipairs(unreachable) do
      out[#out + 1] = "\27[31m" .. cut(u.host .. ": unreachable", cols) .. RESET
    end
  end
  io.write(table.concat(out, "\n"), "\n")
  io.stdout:flush()
end

-- Events from this server redraw immediately; other hosts are picked up by
-- the timer (a script hears only the server it connects to).
rex.on("terminal.program_status_changed", draw)
rex.on("terminal.program_status_removed", draw)
rex.after(0, draw)
rex.every(EVERY, draw)
