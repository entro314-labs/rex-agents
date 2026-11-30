-- tab-labels.lua - names each shell tab after the project it is in.
--
--   rex --autostart=false do --all ~/.config/rex/scripts/tab-labels.lua [dry=true]
--
-- Rex shows an unnamed shell tab as the program and its directory, such as
-- "zsh ~/code/work/shipline", and the sidebar cuts that off before the folder
-- that tells tabs apart. This labels such a tab with the project instead:
-- the git repository's folder and the path inside it ("shipline",
-- "shipline/apps/web"), or the folder's own name outside a repository.
--
-- A tab is labelled only while it has no better name:
--   - A tab named by you or by another script is never touched.
--   - While the foreground program shows a title of its own, as Claude Code
--     and editors do, the label is removed so Rex shows that title.
--   - In a tab with several panes the focused pane decides. The label
--     follows it at that pane's next directory, program or title change.
--
-- Run it against the local server only: git runs on the machine running the
-- script, so another host's directories can't be resolved. install.sh starts
-- it as a service. Each change is printed; dry=true prints without labelling.

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local dry = rex.args.dry == true
local HOME = os.getenv("HOME")

local ours = {} -- window_id -> the label this script last gave it
local project_of = {} -- directory -> its label, so git is asked once per directory

local function project(dir)
  if project_of[dir] == nil then
    local r, err = rex.exec({ "git", "-C", dir, "rev-parse", "--show-toplevel", "--show-prefix" }, { timeout = 5 })
    local top, prefix
    if r == nil then
      rex.log("error", "git: " .. tostring(err))
    elseif r.ok then -- not ok: the directory isn't in a repository
      top, prefix = r.stdout:match("^([^\n]+)\n([^\n]*)")
    end
    project_of[dir] = lib.project_label(dir, HOME, top, prefix)
  end
  return project_of[dir]
end

--- The label a pane's tab should have, or "" to let Rex show the program's
--- own title.
local function wanted(session_id, block_id)
  local fg = lib.block_method(nil, session_id, block_id, "process").foreground
  if fg ~= nil and not lib.is_shell(fg.name) then
    local t = lib.block_method(nil, session_id, block_id, "title")
    if t.title ~= "" and t.owner ~= nil and t.owner.pid == fg.pid then
      return ""
    end
  end
  local dir = lib.pane_dir(nil, session_id, block_id)
  return dir and project(dir) or ""
end

--- Brings the label of the tab that `block_id` is the focused pane of up to
--- date. `adopt` also takes over a label that already matches, which is how
--- a restarted script recognizes the labels it set before.
local function apply(session_id, block_id, adopt)
  lib.attach(nil, session_id)
  local view = lib.call(nil, "session.view", { session_id = session_id })
  for _, w in ipairs(view.windows or {}) do
    if w.focused_block_id == block_id then
      local label = wanted(session_id, block_id)
      local default = lib.is_default_window_label(w.label)
      if not default and ours[w.window_id] ~= w.label and not (adopt and w.label == label) then
        ours[w.window_id] = nil
        return -- named by a person or another script
      end
      ours[w.window_id] = label ~= "" and label or nil
      if label ~= (default and "" or w.label) then
        print(os.date("%H:%M:%S") .. "\t" .. (view.label or session_id) .. "\t" .. (label ~= "" and label or "(program's title)"))
        io.stdout:flush()
        if not dry then
          lib.call(nil, "session.set_window_label", { session_id = session_id, window_id = w.window_id, label = label })
        end
      end
      return
    end
  end
end

for _, event in ipairs({ "terminal.pwd_changed", "terminal.process_changed", "terminal.title_changed" }) do
  rex.on(event, function(ctx)
    apply(ctx.session_id, ctx.block_id, false)
  end)
end

rex.on("window_closed", function(_, ev)
  ours[ev.window_id] = nil
end)

-- Tabs that are already open send no event until something changes in them.
for _, s in ipairs(lib.call(nil, "session.list", {}).sessions or {}) do
  lib.attach(nil, s.session_id)
  local view = lib.call(nil, "session.view", { session_id = s.session_id })
  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == w.focused_block_id and b.creator_name == lib.TERMINAL then
          -- A tab can close between the listing and the calls; that must not end the script.
          local ok, err = pcall(apply, s.session_id, b.block_id, true)
          if not ok then
            rex.log("error", "tab-labels: " .. tostring(err))
          end
        end
      end
    end
  end
end
