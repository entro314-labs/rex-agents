-- Unit tests for the pure helpers in agents_lib.lua.
--   rex do ~/.config/rex/tests/unit.lua

local lib = dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/agents_lib.lua")

local failures = 0
local function eq(name, got, want)
  if got ~= want then
    failures = failures + 1
    print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
  else
    print("ok   " .. name)
  end
end

-- pick_record: the most urgent record wins, regardless of order.
eq("pick blocked over working", lib.pick_record({ { state = "working" }, { state = "blocked" } }).state, "blocked")
eq("pick error over done", lib.pick_record({ { state = "done" }, { state = "error" } }).state, "error")
eq("pick unknown last", lib.pick_record({ { state = "weird" }, { state = "idle" } }).state, "idle")
eq("pick none", lib.pick_record({}), nil)

-- next_target: skips the current pane and panes that don't need the user.
local rows = {
  { block_id = "a", state = "blocked" },
  { block_id = "b", state = "done" },
  { block_id = "c", state = "working" },
}
eq("next is blocked", lib.next_target(rows, nil).block_id, "a")
eq("next skips current", lib.next_target(rows, lib.pane_key(nil, "a")).block_id, "b")
eq("same block id on another host is not current", lib.next_target({ { host = "h", block_id = "a", state = "blocked" } }, lib.pane_key(nil, "a")).host, "h")
eq("next ignores working", lib.next_target({ { block_id = "c", state = "working" } }, nil), nil)

-- seen: reviewed done panes are skipped until they report again.
local done_rows = {
  { block_id = "x", state = "done", updated_at = "t1" },
  { block_id = "y", state = "done", updated_at = "t1" },
}
eq("next skips reviewed done", lib.next_target(done_rows, nil, { [lib.pane_key(nil, "x")] = "t1" }).block_id, "y")
eq("next revisits after new report", lib.next_target(done_rows, nil, { [lib.pane_key(nil, "x")] = "t0", [lib.pane_key(nil, "y")] = "t1" }).block_id, "x")
eq("next never skips blocked", lib.next_target({ { block_id = "b", state = "blocked", updated_at = "t1" } }, nil, { [lib.pane_key(nil, "b")] = "t1" }).block_id, "b")

-- slug
eq("slug basic", lib.slug("Fix the login redirect!"), "fix-the-login-redirect")
eq("slug trims to max", lib.slug("aaaa bbbb cccc", 9), "aaaa-bbbb")
eq("slug empty", lib.slug("!!!"), "agent")

-- sort_rows: urgency first, then oldest report first.
local sorted = lib.sort_rows({
  { block_id = "w", state = "working", updated_at = "1" },
  { block_id = "d2", state = "done", updated_at = "3" },
  { block_id = "d1", state = "done", updated_at = "2" },
  { block_id = "b", state = "blocked", updated_at = "9" },
})
eq("sort order", sorted[1].block_id .. sorted[2].block_id .. sorted[3].block_id .. sorted[4].block_id, "bd1d2w")

-- tail_lines
eq("tail last 2", lib.tail_lines("a\nb\nc\n\n  \n", 2), "b\nc")
eq("tail more than all", lib.tail_lines("a\nb", 10), "a\nb")

-- url_path
eq("url path decodes", lib.url_path("file://host/Users/me/My%20Dir"), "/Users/me/My Dir")

-- parse_supervisor_reply: only a clean single ANSWER line is ever sent.
local v, t = lib.parse_supervisor_reply("ANSWER: 2\n")
eq("reply answer", v .. "|" .. t, "answer|2")
v, t = lib.parse_supervisor_reply("ESCALATE: deletes data")
eq("reply escalate", v .. "|" .. t, "escalate|deletes data")
eq("reply two lines escalates", (lib.parse_supervisor_reply("ANSWER: 1\nANSWER: 2")), "escalate")
eq("reply empty answer escalates", (lib.parse_supervisor_reply("ANSWER:   ")), "escalate")
eq("reply prose escalates", (lib.parse_supervisor_reply("Sure, I think 2")), "escalate")
eq("reply nil escalates", (lib.parse_supervisor_reply(nil)), "escalate")

rex.stop(failures == 0 and 0 or 1)
