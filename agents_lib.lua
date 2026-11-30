-- agents_lib.lua - shared helpers for the agent actions (agents.lua) and the
-- agent scripts (scripts/*.lua).
--
-- An "agent pane" is any terminal block holding OSC 7501 Program Status
-- records (https://www.superlogical.com/rex/docs/build/program-status).
-- Claude Code reports them natively; anything else that emits the sequence
-- shows up too.
--
-- Every function that talks to Rex takes a `host`: nil for the server the
-- code runs against, or the label of another server from `rex hosts`
-- (`rex.servers()`), reached through `rex.server(label)`.
--
-- Loaded with require("agents_lib") from init.lua and with dofile() from
-- scripts, so it must only use API that works in both places at call time.

local M = {}

M.TERMINAL = "com.superlogical.terminal"

--- Urgency order used everywhere a pane needs the user: lower is sooner.
M.RANK = { blocked = 1, error = 2, done = 3, working = 4, idle = 5 }

local function rank(state)
  return M.RANK[state] or 9
end
M.rank = rank

--- The API table for `host`: `rex` itself, or the other server's handle.
local function api(host)
  if host == nil then
    return rex
  end
  return rex.server(host)
end

--- Calls a server method on `host` and raises with context instead of
--- returning nil.
function M.call(host, method, args)
  local result, err = api(host).call(method, args)
  if result == nil then
    error((host and (host .. ": ") or "") .. method .. ": " .. tostring(err), 0)
  end
  return result
end

--- Attaches the connection to `session_id`; calls into a session fail with
--- "stream is not attached" until then.
function M.attach(host, session_id)
  M.call(host, "session.attach", { session_id = session_id })
end

--- Calls a terminal block method, such as program_status or format.
function M.block_method(host, session_id, block_id, method, args)
  return M.call(host, "block.method", {
    session_id = session_id,
    block_id = block_id,
    method = method,
    args = args,
  })
end

--- Returns the most urgent record of a pane, or nil when it has none.
function M.pick_record(records)
  local best
  for _, r in ipairs(records or {}) do
    if best == nil or rank(r.state) < rank(best.state) then
      best = r
    end
  end
  return best
end

--- Reads a terminal block's status records.
function M.program_status(host, session_id, block_id)
  return M.block_method(host, session_id, block_id, "program_status").records or {}
end

--- Lists the agent panes on one server, one row per pane, using its most
--- urgent record.
local function scan_host(host)
  local rows = {}
  for _, s in ipairs(M.call(host, "session.list", {}).sessions or {}) do
    M.attach(host, s.session_id)
    local view = M.call(host, "session.view", { session_id = s.session_id })
    local window_label = {}
    for _, w in ipairs(view.windows or {}) do
      window_label[w.window_id] = w.label
    end
    local blocks = M.call(host, "session.list_blocks", { session_id = s.session_id }).blocks or {}
    for _, b in ipairs(blocks) do
      if b.creator_name == M.TERMINAL then
        local rec = M.pick_record(M.program_status(host, s.session_id, b.block_id))
        if rec ~= nil then
          rows[#rows + 1] = {
            host = host,
            session_id = s.session_id,
            session = s.label,
            window_id = b.window_id,
            window = window_label[b.window_id],
            block_id = b.block_id,
            pane = b.label,
            state = rec.state,
            kind = rec.kind,
            app = rec.effective_app or rec.app,
            msg = rec.msg,
            updated_at = rec.updated_at,
          }
        end
      end
    end
  end
  return rows
end

--- Sorts rows most urgent first; within a state, the one waiting longest
--- first. RFC 3339 strings sort chronologically (across hosts this assumes
--- their clocks agree, which NTP makes close enough for ordering).
function M.sort_rows(rows)
  table.sort(rows, function(a, b)
    if rank(a.state) ~= rank(b.state) then
      return rank(a.state) < rank(b.state)
    end
    return (a.updated_at or "") < (b.updated_at or "")
  end)
  return rows
end

--- Lists every agent pane on this server and every other server in
--- `rex hosts`. Returns the rows and a list of { host, error } for servers
--- that couldn't be read (asleep, offline), so callers can show them
--- instead of silently dropping a machine.
---
--- Works in `rex do` scripts only: there `rex.server(label)` connects to
--- the host itself. In a config action, rex.server reaches only servers the
--- invoking client is connected to, so actions run this through the
--- agents-scan.lua script instead.
function M.scan()
  local rows, unreachable = scan_host(nil), {}
  for _, host in ipairs(rex.servers() or {}) do
    local ok, result = pcall(scan_host, host)
    if ok then
      for _, row in ipairs(result) do
        rows[#rows + 1] = row
      end
    else
      unreachable[#unreachable + 1] = { host = host, error = tostring(result) }
    end
  end
  return M.sort_rows(rows), unreachable
end

--- Key identifying a pane across hosts.
function M.pane_key(host, block_id)
  return (host or "") .. "|" .. block_id
end

--- Picks the pane "next agent" should jump to: the most urgent pane that
--- needs the user (blocked, error, done), skipping the current pane.
---
--- `done` and `error` records outlive the user looking at them (Claude Code
--- never reports `idle` after `done`), so `seen` maps pane_key to the
--- `updated_at` of the record last jumped to; a done/error row with the same
--- `updated_at` was already reviewed and is skipped. Blocked rows are never
--- skipped: they still need the user.
function M.next_target(rows, current_key, seen)
  seen = seen or {}
  for _, row in ipairs(rows) do
    local key = M.pane_key(row.host, row.block_id)
    local reviewed = row.state ~= "blocked" and seen[key] ~= nil and seen[key] == row.updated_at
    if rank(row.state) <= M.RANK.done and key ~= current_key and not reviewed then
      return row
    end
  end
  return nil
end

--- Turns a task into a short branch/label slug: "Fix the login redirect!"
--- becomes "fix-the-login-redirect".
function M.slug(text, max_len)
  local s = text:lower():gsub("[^%w]+", "-"):gsub("^-+", ""):gsub("-+$", "")
  s = s:sub(1, max_len or 40):gsub("-+$", "")
  if s == "" then
    s = "agent"
  end
  return s
end

--- Returns the last `n` lines of `text`, dropping trailing blank lines.
function M.tail_lines(text, n)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  while #lines > 0 and lines[#lines]:match("^%s*$") do
    lines[#lines] = nil
  end
  local first = math.max(1, #lines - n + 1)
  return table.concat(lines, "\n", first, #lines)
end

--- Reads a pane's screen and scrollback as plain text, last `n` lines.
function M.capture(host, session_id, block_id, n)
  local r = M.block_method(host, session_id, block_id, "format", { trim = true, unwrap = true })
  return M.tail_lines(r.content or "", n)
end

--- Parses the supervisor's one-line verdict from `claude -p` output.
--- Returns "answer", text  or  "escalate", reason. Anything that isn't a
--- well-formed, non-empty, single-line ANSWER escalates, so a confused
--- reply can never be typed into an agent.
function M.parse_supervisor_reply(output)
  local lines = {}
  for line in (output or ""):gmatch("[^\r\n]+") do
    if not line:match("^%s*$") then
      lines[#lines + 1] = line
    end
  end
  if #lines ~= 1 then
    return "escalate", "reply was not exactly one line"
  end
  local answer = lines[1]:match("^%s*ANSWER:%s*(.-)%s*$")
  if answer ~= nil and answer ~= "" then
    return "answer", answer
  end
  local reason = lines[1]:match("^%s*ESCALATE:%s*(.-)%s*$")
  return "escalate", reason or ("unrecognized reply: " .. lines[1])
end

--- Decodes a percent-encoded file:// URL (as OSC 7 reports it) to a path.
function M.url_path(url)
  local path = url:gsub("^file://[^/]*", "")
  return (path:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

--- The working directory of a pane's foreground program, or nil.
function M.pane_dir(host, session_id, block_id)
  local p = M.block_method(host, session_id, block_id, "process")
  if p.foreground ~= nil and p.foreground.cwd ~= nil and p.foreground.cwd ~= "" then
    return p.foreground.cwd
  end
  local r = M.block_method(host, session_id, block_id, "pwd")
  if r.pwd ~= nil and r.pwd ~= "" then
    return M.url_path(r.pwd)
  end
  return nil
end

local SHELLS = {}
for _, name in ipairs({ "sh", "bash", "zsh", "fish", "dash", "ksh", "csh", "tcsh", "nu", "elvish", "xonsh", "pwsh" }) do
  SHELLS[name] = true
end

--- Whether a process name, as `process` and `title` report it, is a shell.
--- A login shell's name starts with a dash.
function M.is_shell(name)
  return name ~= nil and SHELLS[(name:gsub("^%-", ""))] == true
end

--- Whether a window label is the one Rex makes from the window's ID, such as
--- "Window 89abcdef", which the app replaces with the program and its path.
function M.is_default_window_label(label)
  return label:match("^Window %x%x%x%x%x%x%x%x$") ~= nil
end

--- The pane that names a tab, from a window of `session.view`: its focused
--- pane, or its only tiled pane while a floating panel has the focus. nil
--- when a panel has the focus over a split, where the pane can't be told.
function M.tab_pane(window)
  for _, layer in ipairs(window.layers or {}) do
    if layer.kind == "tiled" then
      local blocks = layer.blocks or {}
      for _, b in ipairs(blocks) do
        if b.block_id == window.focused_block_id then
          return b
        end
      end
      return #blocks == 1 and blocks[1] or nil
    end
  end
  return nil
end

--- The name to show for directory `dir`: the repository's folder and the
--- path inside it ("shipline/apps/web"), or the folder's own name outside a
--- repository. `top` and `prefix` are what
--- `git rev-parse --show-toplevel --show-prefix` prints there, nil outside a
--- repository.
function M.project_label(dir, home, top, prefix)
  local function base(path)
    return path:match("([^/]+)/*$") or "/"
  end
  if top ~= nil then
    local inside = (prefix or ""):gsub("/+$", "")
    return inside == "" and base(top) or (base(top) .. "/" .. inside)
  end
  if dir == home then
    return "~"
  end
  return base(dir)
end

return M
