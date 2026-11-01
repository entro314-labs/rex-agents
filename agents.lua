-- agents.lua - custom actions for running coding agents in Rex, across
-- this server and every server in `rex hosts`.
--
--   rex do agents                     every agent pane on every host, most urgent first
--   rex do agent_next                 focus the next pane that needs you
--   rex do agent_new task="..." [host=] [session=] [dir=] [worktree=false] [focus=false]
--   rex do agent_handoff [host=] [session=] [block=] [note=]   continue a pane's work in a new agent
--   rex do agents_panel               toggle a floating overview panel
--   rex do agent_supervisor [live=true]                        open the supervisor tab
--
-- Status comes from OSC 7501 Program Status records, so the overview works
-- for any program that reports status, not only Claude Code.
--
-- Reaching other hosts: a config action can only call servers the client
-- that invoked it is connected to, and a plain CLI call is connected to
-- none. So cross-host work goes through the `rex` CLI (rex.exec finds it
-- next to the server), which connects to `rex hosts` itself. Actions that
-- create panes on another host run that host's own copy of this file, so
-- git, files and `claude` are always the ones on the machine where the
-- agent runs. Install this config on every host.

local lib = require("agents_lib")

local CONFIG_DIR = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex"
local SCRIPTS = CONFIG_DIR .. "/scripts/"
local SHELL = lib.TERMINAL .. ".shell"
local PANEL_LABEL = "agents-panel"

-- pane_key -> updated_at of the record agent_next last jumped to. Lives as
-- long as the loaded config (reset by `rex config reload` or a server
-- restart), which is enough to stop re-visiting reviewed done panes.
local seen = {}

-- Path of the rex CLI. Linux packages put it on PATH. On macOS it lives
-- inside the app bundle and the server's PATH doesn't include it, but the
-- server is that same binary, so the parent of a command it starts is it.
local rex_bin

local function find_rex()
  if rex_bin == nil then
    local r, err = rex.exec({ "sh", "-c", "command -v rex || ps -o comm= -p $PPID" })
    local path = r and r.ok and r.stdout:gsub("%s+$", "") or ""
    if not path:match("/rex$") then
      error("can't find the rex CLI: " .. tostring(err or (r and r.stderr) or path), 0)
    end
    rex_bin = path
  end
  return rex_bin
end

--- Runs the rex CLI and returns its decoded --json output.
local function rex_cli(args)
  local argv = { find_rex() }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  local r, err = rex.exec(argv, { timeout = 25 })
  if r == nil then
    error("rex: " .. tostring(err), 0)
  end
  if not r.ok then
    error("rex " .. table.concat(args, " ") .. ": " .. (r.timed_out and "timed out" or r.stderr), 0)
  end
  if r.stdout:match("^%s*$") then
    return {}
  end
  local data, derr = rex.json.decode(r.stdout)
  if derr ~= nil then
    error("rex " .. table.concat(args, " ") .. ": bad JSON: " .. derr, 0)
  end
  return data
end

--- Runs action `name` from the config on `host`, in `session` (label, ID
--- or ID suffix; default: the host's first session, created if it has none).
local function run_remote(host, name, args, session)
  if session == nil then
    local list = rex_cli({ "-S", host, "ls", "--json" })
    local first = (list.sessions or list)[1]
    session = first and first.session_id
      or rex_cli({ "-S", host, "new", "agents", "--json" }).session_id
  end
  local r = rex_cli({ "-S", host, "do", name, "-s", session, "--args", rex.json.encode(args), "--json" })
  r.host = host
  return r
end

--- Finds a session on this server by ID, ID suffix, or label.
local function resolve_session(want)
  for _, s in ipairs(lib.call(nil, "session.list", {}).sessions or {}) do
    if s.session_id == want or s.label == want or s.session_id:sub(-#want) == want then
      return s.session_id
    end
  end
  error("no session " .. want, 0)
end

--- Opens a tab in this server's session running `command` in `cwd`.
local function open_tab(session_id, label, command, cwd, focus)
  local w, err = rex.session.new_window({
    session_id = session_id,
    window_label = label,
    focus = focus ~= false,
    layout = rex.layout.block({
      flavor = SHELL,
      options = {
        command = command,
        cwd = cwd,
        -- Keep the pane after the program exits so its last output stays readable.
        exit = { on_completion = false },
      },
    }),
  })
  if w == nil then
    error("new_window: " .. tostring(err), 0)
  end
  return w
end

local function git(dir, ...)
  local r, err = rex.exec({ "git", "-C", dir, ... })
  if r == nil then
    error("git: " .. tostring(err), 0)
  end
  return r
end

local function scan()
  return rex_cli({ "do", SCRIPTS .. "agents-scan.lua", "--json" })
end

rex.action({
  name = "agents",
  title = "Agents: Overview",
  description = "List every pane that reports a program status, on every host, most urgent first.",
  category = "Agents",
  run = function()
    return scan()
  end,
})

rex.action({
  name = "agent_next",
  title = "Agents: Next Needing Attention",
  description = "Focus the next pane that is blocked, failed, or finished, across all sessions and hosts.",
  category = "Agents",
  keywords = "blocked done inbox attention",
  run = function(ctx)
    local current = ctx.block_id and lib.pane_key(nil, ctx.block_id)
    local target = lib.next_target(scan().agents or {}, current, seen)
    if target == nil then
      return { target = nil }
    end
    seen[lib.pane_key(target.host, target.block_id)] = target.updated_at
    local focus = { session_id = target.session_id, block_id = target.block_id }
    if target.host == nil then
      lib.call(nil, "session.focus_block", focus)
    else
      rex_cli({ "-S", target.host, "api", "call", "-s", target.session_id, "session.focus_block", rex.json.encode(focus) })
    end
    -- focus_block changes the session's own focus. Showing it in the app is
    -- a client action, possible for this server's sessions only: the app has
    -- no action to open another host's session, so for a remote target the
    -- tab is focused there and the result says where it is.
    local shown = false
    if target.host == nil and ctx.client_id ~= nil then
      rex.client.queue("session.select", { session_id = target.session_id, window_id = target.window_id })
      shown = true
    end
    return { target = target, shown = shown }
  end,
})

rex.action({
  name = "agent_new",
  title = "Agents: New Claude Code Agent",
  description = "Open a tab running Claude Code on a task, in a fresh git worktree when the folder is a repo.",
  category = "Agents",
  args = {
    task = "string",
    host = "string?",
    session = "string?",
    dir = "string?",
    worktree = "boolean?",
    focus = "boolean?",
  },
  run = function(ctx, args)
    if args.host ~= nil then
      local remote = { task = args.task, dir = args.dir, worktree = args.worktree, focus = args.focus }
      return run_remote(args.host, "agent_new", remote, args.session)
    end
    local session_id = args.session and resolve_session(args.session) or ctx.session_id
    if session_id == nil then
      error("no session: run inside Rex, or pass -s or session=", 0)
    end
    local dir = args.dir
      or (ctx.block_id and lib.pane_dir(nil, session_id, ctx.block_id))
      or os.getenv("HOME")
    local slug = lib.slug(args.task)
    -- Claude Code's own --worktree puts the worktree inside the repo
    -- (.claude/worktrees/<slug>, branch worktree-<slug>), so it inherits the
    -- repo's folder trust. A worktree elsewhere would stop at the trust
    -- prompt before the task starts, without reporting any status.
    local top = git(dir, "rev-parse", "--show-toplevel")
    local command, cwd, branch = { "claude", args.task }, dir, nil
    if top.ok and args.worktree ~= false then
      command = { "claude", "--worktree", slug, args.task }
      cwd = top.stdout:gsub("%s+$", "") .. "/.claude/worktrees/" .. slug
      branch = "worktree-" .. slug
    end
    local w = open_tab(session_id, slug, command, dir, args.focus)
    return {
      session_id = session_id,
      window_id = w.window_id,
      block_id = (w.block_ids or {})[1],
      cwd = cwd,
      branch = branch,
    }
  end,
})

--- Reads the Claude Code session ID of the claude process `pid`, from the
--- per-process file Claude Code keeps in ~/.claude/sessions.
local function claude_session_id(pid)
  local f = io.open(os.getenv("HOME") .. "/.claude/sessions/" .. pid .. ".json", "r")
  if f == nil then
    return nil
  end
  local text = f:read("*a")
  f:close()
  local data = rex.json.decode(text)
  return data and data.sessionId
end

rex.action({
  name = "agent_handoff",
  title = "Agents: Hand Off Pane to New Agent",
  description = "Start a new Claude Code agent that continues the work of another pane.",
  category = "Agents",
  keywords = "continue fork transcript",
  args = { host = "string?", session = "string?", block = "string?", note = "string?", focus = "boolean?" },
  run = function(ctx, args)
    if args.host ~= nil then
      if args.block == nil or args.session == nil then
        error("session= and block= are required with host=", 0)
      end
      return run_remote(args.host, "agent_handoff", { block = args.block, note = args.note, focus = args.focus }, args.session)
    end
    local session_id = args.session and resolve_session(args.session) or ctx.session_id
    local block_id = args.block or ctx.block_id
    if session_id == nil or block_id == nil then
      error("no pane: run from a pane, or pass session= and block=", 0)
    end
    local proc = lib.block_method(nil, session_id, block_id, "process")
    local fg = proc.foreground or {}
    local cwd = lib.pane_dir(nil, session_id, block_id) or os.getenv("HOME")

    -- Claude Code runs full-screen, so its scrollback is only the visible
    -- screen. Forking its conversation carries the whole context instead.
    local sid = fg.argv0 == "claude" and fg.pid and claude_session_id(fg.pid)
    local command, mode
    if sid then
      command = { "claude", "--resume", sid, "--fork-session" }
      if args.note then
        command[#command + 1] = args.note
      end
      mode = "fork"
    else
      local path = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "")
        .. "/rex-handoff-" .. block_id:sub(-12) .. "-" .. os.time() .. ".txt"
      local f, err = io.open(path, "w")
      if f == nil then
        error("handoff file: " .. tostring(err), 0)
      end
      f:write(lib.capture(nil, session_id, block_id, 5000))
      f:close()
      command = {
        "claude",
        "You are taking over work from another terminal. Its transcript (screen and scrollback) is in "
          .. path .. ". Read it, work out what was being done and where it stopped, then continue."
          .. (args.note and (" " .. args.note) or ""),
      }
      mode = "transcript"
    end
    local w = open_tab(session_id, "handoff", command, cwd, args.focus)
    return { session_id = session_id, block_id = (w.block_ids or {})[1], cwd = cwd, mode = mode }
  end,
})

--- Finds the floating layer holding the overview panel in a session view.
local function find_panel(view)
  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.label == PANEL_LABEL and layer.kind ~= "tiled" then
          return layer.layer_id
        end
      end
    end
  end
  return nil
end

rex.action({
  name = "agents_panel",
  title = "Agents: Toggle Overview Panel",
  description = "Show or hide a floating panel listing every agent pane and its state.",
  category = "Agents",
  run = function(ctx)
    if ctx.session_id == nil then
      error("no session: run inside Rex or pass -s SESSION", 0)
    end
    local view = lib.call(nil, "session.view", { session_id = ctx.session_id })
    local layer_id = find_panel(view)
    if layer_id ~= nil then
      lib.call(nil, "session.close_layer", { session_id = ctx.session_id, layer_id = layer_id })
      return { open = false }
    end
    local r = lib.call(nil, "session.new_layer", {
      session_id = ctx.session_id,
      bounds = { 0.5, 0.04, 0.48, 0.45 },
      focus = false,
      layout = {
        block = {
          flavor = SHELL,
          label = PANEL_LABEL,
          options = { command = { "rex", "do", SCRIPTS .. "agents-panel.lua" } },
        },
      },
    })
    return { open = true, layer_id = r.layer_id }
  end,
})

rex.action({
  name = "agent_supervisor",
  title = "Agents: Open Supervisor",
  description = "Open a tab that answers agents' simple questions and leaves the rest to you. Dry run unless live=true.",
  category = "Agents",
  args = { live = "boolean?" },
  run = function(ctx, args)
    if ctx.session_id == nil then
      error("no session: run inside Rex or pass -s SESSION", 0)
    end
    local live = args.live == true and "live=true" or "live=false"
    -- One pane per server: a script hears events only from the server it
    -- connects to, so each host gets its own supervisor.
    local function pane(host)
      local cmd = { "rex" }
      if host ~= nil then
        cmd[#cmd + 1] = "-S"
        cmd[#cmd + 1] = host
      end
      for _, a in ipairs({ "do", "--all", SCRIPTS .. "agent-supervisor.lua", live, "host=" .. (host or "local") }) do
        cmd[#cmd + 1] = a
      end
      return rex.layout.block({ flavor = SHELL, options = { command = cmd, exit = { on_completion = false } } })
    end
    local layout = pane(nil)
    for _, h in ipairs(lib.call(nil, "hosts.list", {}).hosts or {}) do
      layout = rex.layout.vertical(0.5, layout, pane(h.label))
    end
    local w, err = rex.session.new_window({ session_id = ctx.session_id, window_label = "supervisor", layout = layout })
    if w == nil then
      error("new_window: " .. tostring(err), 0)
    end
    return { window_id = w.window_id }
  end,
})
