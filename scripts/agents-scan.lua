-- agents-scan.lua - print every agent pane on every host as JSON.
--
--   rex do ~/.config/rex/scripts/agents-scan.lua --json
--
-- The multi-host scan has to run in a script (see lib.scan); the config
-- actions call this through the CLI.

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local rows, unreachable = lib.scan()
return { agents = rows, unreachable = unreachable }
