-- StakeoutProbe's headers procedure (#115), on the stubbed quest log with
-- collapsible headers (wow_stubs.lua): it opens every collapsed header, reads
-- every quest, closes the same headers again, and says so. Loaded on the
-- ForeverProbe host alone, as its own module. Runs locally only, as
-- test_probe does: CI sets FOREVERPROBE_OPTIONAL=1 and this file skips itself.
dofile("tests/wow_stubs.lua")
local H = dofile("tests/harness.lua")

local root = (os.getenv("FOREVERPROBE") or "../ForeverProbe"):gsub("\\", "/"):gsub("/$", "")
local toc = io.open(root .. "/ForeverProbe.toc", "rb")
if not toc then
    if os.getenv("FOREVERPROBE_OPTIONAL") == "1" then
        Kit.skip("test_probe_headers", "ForeverProbe is private and local; the probe tests run locally")
    end
    error("ForeverProbe checkout not found at " .. root .. ": clone it there or set FOREVERPROBE", 0)
end
local hostFiles = {}
for line in toc:read("*a"):gmatch("[^\r\n]+") do
    if line:match("%.lua$") and not line:match("^#") then hostFiles[#hostFiles + 1] = root .. "/" .. line end
end
toc:close()
for _, g in ipairs({ "ForeverProbe", "ForeverProbeDB", "StakeoutProbeDB", "SLASH_FOREVERPROBE1",
                     "SLASH_FOREVERPROBE2" }) do
    WoW.allowGlobal(g)
end
for _, file in ipairs(hostFiles) do assert(loadfile(file))("ForeverProbe", {}) end
WoW.fire("ADDON_LOADED", "ForeverProbe")

local ns = { Probe = ForeverProbe:Module("StakeoutProbe", { api = 1, cmd = "so" }) }
assert(loadfile("Tools/StakeoutProbe/Headers.lua"))("StakeoutProbe", ns)
WoW.fire("ADDON_LOADED", "StakeoutProbe")
WoW.fire("PLAYER_LOGIN")
local P = ns._test.headers
-- A client whose collapsed headers hide their quests: what the probe looked
-- for (Forever hides nothing, §12 `headers`).
WoW.questCollapseHides = true

local function row(text) return { text = text, type = "monster", finished = false } end
local function log()
    return {
        { header = true, title = "Durotar", sortKey = 1 },
        { questID = 1, title = "Shown", rows = { row("0/6 Crawler slain") } },
        { header = true, title = "The Barrens", sortKey = 2, collapsed = true },
        { questID = 2, title = "Hidden", rows = { row("0/6 Quilboar slain") } },
        { header = true, title = "Mulgore", sortKey = 3, collapsed = true },
        { questID = 3, title = "Hidden too", rows = { row("0/6 Plainstrider slain") } },
    }
end

-- Nothing collapsed: Read says what to do, and stays.
WoW.questLog = { { header = true, title = "Durotar", sortKey = 1 }, { questID = 1, title = "Shown", rows = {} } }
local ok, err = pcall(P.readBefore)
check(not ok and tostring(err):find("collapse one", 1, true), "no collapsed header: Read asks for one: " .. tostring(err))

-- A collapsed header and every quest still listed: the finding, logged, and
-- the procedure goes on.
WoW.questLog = { { header = true, title = "Durotar", sortKey = 1 }, { questID = 1, title = "Shown", rows = {} },
                 { header = true, title = "The Barrens", sortKey = 2, collapsed = true } }
local okAll, lineAll = P.readBefore()
check(okAll and tostring(lineAll):find("still listed", 1, true), "every quest listed: Read records the finding: " .. tostring(lineAll))

-- Two collapsed headers with a quest each.
local q = log()
WoW.questLog, WoW.questHeaderCalls = q, {}
check(P.readBefore(), "Read: two headers collapsed, two quests hidden")
local good, line = P.expandRead("out of combat")
check(good, "Run: no error, headers restored: " .. tostring(line))
eq(table.concat(WoW.questHeaderCalls, ","), "expand Mulgore,expand The Barrens,collapse Mulgore,collapse The Barrens",
    "opened from the last row up, closed the same way")
eq(P.H["out of combat"].found, 3, "every quest read with them open")
eq(#P.H["out of combat"].hidden, 2, "the two hidden ones named")
eq(P.H["out of combat"].keyed, "headerSortKey", "headers keyed by headerSortKey")
check(q[3].collapsed and q[5].collapsed and not q[1].collapsed, "the player's header state is as it was")

-- The updates after a run are counted for 3 s.
local waiting = P.settle()
check(not waiting, "settle waits")
WoW.fire("QUEST_LOG_UPDATE")
WoW.advance(3.5)
local settled, detail = P.settle()
check(settled and tostring(detail):find("QUEST_LOG_UPDATE 1 in 3 s", 1, true), "settle counts them: " .. tostring(detail))

-- A header with no sortKey and no readable title is left shut (it couldn't be
-- found again to close).
q = log()
q[3].sortKey, q[3].title = nil, nil
WoW.questLog, WoW.questHeaderCalls = q, {}
P.expandRead("unkeyed")
eq(table.concat(WoW.questHeaderCalls, ","), "expand Mulgore,collapse Mulgore", "an unkeyed header isn't opened")

-- The procedure is defined and starts.
SlashCmdList.FOREVERPROBE("steps so headers")
local rec = ForeverProbe.db.steps.records["StakeoutProbe/headers"]
eq(rec and rec.status, "active", "procedure headers starts")
SlashCmdList.FOREVERPROBE("steps stop")
eq(#WoW.chat, 0, "nothing in chat")

done("test_probe_headers")
