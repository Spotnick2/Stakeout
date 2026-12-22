------------------------------------------------------------
-- test_settings.lua - the settings write path, the load check, the login
-- notices, the nameplate range, and event registration reporting.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
local H = dofile("tests/harness.lua")

------------------------------------------------------------
-- Every write to StakeoutDB is inside the config-owner region
------------------------------------------------------------
-- Every Lua file the TOC loads, not only the core: a second file writing
-- StakeoutDB directly would bypass the owner as surely as the core could.
local source = assert(H.readFile("Stakeout.lua"))
local inOwner, owners, offenders = false, 0, {}
local scanned = 0
for _, file in ipairs(H.tocFiles()) do
    if file:match("%.lua$") then
        scanned = scanned + 1
        local lineNo = 0
        for line in (assert(H.readFile(file)) .. "\n"):gmatch("([^\n]*)\n") do
            lineNo = lineNo + 1
            if line:find("-- config-owner: begin", 1, true) then inOwner = true owners = owners + 1
            elseif line:find("-- config-owner: end", 1, true) then inOwner = false
            elseif not inOwner then
                local code = line:gsub("%-%-.*$", "")
                if code:find("StakeoutDB%.[%w_]+%s*=[^=]") or code:find("StakeoutDB%[[^%]]*%]%s*=[^=]")
                    or code:find("StakeoutDB%.[%w_]+%[[^%]]*%]%s*=[^=]")
                    or code:find("tinsert%(%s*StakeoutDB") or code:find("tremove%(%s*StakeoutDB")
                    or code:find("wipe%(%s*StakeoutDB") or code:find("StakeoutDB%s*=[^=]") then
                    offenders[#offenders + 1] = file .. ":" .. lineNo .. ": " .. line
                end
            end
        end
        check(not inOwner, file .. " closes its config-owner region")
        inOwner = false
    end
end
check(scanned >= 2, "the scan read every TOC Lua file (" .. scanned .. ")")
eq(owners, 1, "exactly one config-owner region; add another only on purpose")
eq(#offenders, 0, "StakeoutDB is written only through the owner region: " .. table.concat(offenders, " | "))

-- svLoadCheck must never be defaulted, or it could never tell a real load.
local defaultsBlock = source:match("local defaults = (%b{})")
check(defaultsBlock and not defaultsBlock:find("svLoadCheck"), "svLoadCheck is not in the defaults")

------------------------------------------------------------
-- A first login (no saved file, no macro backup): notice + defaults
------------------------------------------------------------
local T = WoW.loadAddon()
eq(T.settingsLoaded(), false, "nothing came back from disk")
eq(StakeoutDB.svLoadCheck, 1, "the sentinel is written")
eq(#StakeoutDB.npcList, 0, "defaults: empty watch list")
eq(StakeoutDB.questTargets, false, "defaults: quest targets off (experimental)")
eq(StakeoutDB.questOther, false, "defaults: other quest units off")
eq(StakeoutDB.questHunt, false, "defaults: hunt mode off (#81)")
eq(StakeoutDB.watchUnseen, false, "defaults: no unseen watch buttons (#134)")
eq(type(StakeoutDB.questMutes), "table", "defaults: no quest mutes")
eq(next(StakeoutDB.questMutes), nil, "...an empty table")
-- The mutes are written only by the owner's functions (ns.core exports them).
eq(WoW.ns.core.SetQuestMute("q818", true), true, "a quest mute")
eq(StakeoutDB.questMutes.q818, true, "...is written")
eq(WoW.ns.core.SetQuestMute("q818:c3106:3106", true), true, "a target mute")
eq(WoW.ns.core.SetQuestMute("q818:", true), false, "a malformed key is refused")
eq(WoW.ns.core.SetQuestMute(818, true), false, "...and a number")
eq(WoW.ns.core.PruneQuestMutes({ [1] = true }), 2, "pruning drops both mutes of a quest that left")
eq(next(StakeoutDB.questMutes), nil, "...leaving none")
WoW.flushTimers()   -- no macros at all: the notice waits for the fallback timer
check(WoW.chatText():find("No saved settings for this character, so Stakeout started from its defaults.", 1, true)
    and WoW.chatText():find("/stakeout macro on", 1, true), "a first login: no saved settings said, and the backup offered")
-- #118: the same absence is a new character's first login, so nothing is
-- blamed on the client.
for _, blame in ipairs({ "Blizzard", "bug", "beta", "doesn't reload" }) do
    check(not WoW.chatText():find(blame, 1, true), "#118: the first-login notice doesn't say " .. blame)
end
local noticeAt = select(2, WoW.chatText():gsub("No saved settings", ""))
eq(noticeAt, 1, "...said once")
check(not WoW.chatText():find("Tested on client build", 1, true), "no build note on the measured build")

-- The default list is a copy, not the defaults table itself.
SlashCmdList.STAKEOUT("add Mother Fang")
SlashCmdList.STAKEOUT("clear")
SlashCmdList.STAKEOUT("add Fedfennel")
eq(#StakeoutDB.npcList, 1, "the live list is its own table")

------------------------------------------------------------
-- Nameplate range: left alone. Plates appear at about 40 yd on this client
-- whatever the CVar says (FOREVER-PROBE.md §7), so Stakeout no longer sets it.
------------------------------------------------------------
eq(WoW.cvars.nameplateMaxDistance, "45.000000", "the nameplate range is never touched at load")
WoW.fire("PLAYER_REGEN_ENABLED")
eq(WoW.cvars.nameplateMaxDistance, "45.000000", "nor when combat ends")
eq(T.ApplyNameplateDistance, nil, "there is no nameplate range code left")

------------------------------------------------------------
-- Event registration: throws and refusals are both reported
------------------------------------------------------------
WoW.chat = {}
local probe = CreateFrame("Frame")
T.RegisterEvents(probe, "UNIT_DIED", "NOT_AN_EVENT", "COMBAT_LOG_EVENT_UNFILTERED")
local failures = table.concat(T.eventFailures, ",")
check(failures:find("NOT_AN_EVENT", 1, true), "an event that throws is reported")
check(failures:find("COMBAT_LOG_EVENT_UNFILTERED", 1, true), "an event refused with false is reported")
check(not failures:find("UNIT_DIED", 1, true), "an accepted event is not")
check(WoW.chatText():find("Could not listen for NOT_AN_EVENT", 1, true), "the player is told")
-- Code only: the comments explain why these are gone.
local code = source:gsub("%-%-[^\n]*", "")
check(not code:find("COMBAT_LOG_EVENT_UNFILTERED", 1, true),
    "the addon never registers the combat log (forbidden on this client)")
check(not code:find("SetRaidTarget", 1, true), "the addon never calls SetRaidTarget (forbidden)")
check(not code:find("TargetUnit", 1, true), "no proximity trick (fires for every name)")
check(not code:find("nameplateMaxDistance", 1, true), "the nameplate range CVar is never set (it changed nothing)")

-- A profile from before keeps no trace of the removed option.
WoW.dropEvents()
WoW.loadAddon({ savedDB = { svLoadCheck = 1, maxNameplateDist = true } })
eq(StakeoutDB.maxNameplateDist, nil, "an old saved maxNameplateDist is dropped at load")

done("test_settings")
