------------------------------------------------------------
-- test_macros_login.lua - sessions that start with a Stakeout List macro.
--
-- SavedVariables come back empty (this client); the macro holds the list.
-- It must be restored at login without a click, restoring twice must not
-- duplicate, a late macro load must still restore, and once restored a macro
-- event must not bring back a name removed in combat.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
local H = dofile("tests/harness.lua")

local MARK = "#stakeout"
local function fresh()
    StakeoutDB, Stakeout = nil, nil   -- a new session: the addon's globals start over
    dofile("tests/wow_stubs.lua")     -- and so does the client (events, frames, macros)
end

------------------------------------------------------------
-- Macros present at login
------------------------------------------------------------
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang; Fedfennel")
WoW.SetMacro("Stakeout List 2", MARK .. "\n/stakeout add Gruff Swiftbite")
local T = WoW.loadAddon()

eq(T.macroMode(), true, "an existing Stakeout List macro turns macro mode on")
eq(#StakeoutDB.npcList, 3, "both macros are read back")
eq(StakeoutDB.npcList[1], "Mother Fang", "in order")
eq(StakeoutDB.npcList[3], "Gruff Swiftbite", "including the second macro")
check(WoW.chatText():find("Restored 3 NPCs from your Stakeout List macro", 1, true), "the player is told")
check(not WoW.chatText():find("No saved settings for this character", 1, true),
    "no settings-bug notice when the macro brought the list back")

WoW.fire("UPDATE_MACROS")
eq(#StakeoutDB.npcList, 3, "another restore attempt adds nothing twice")
eq(#WoW.macros, 1, "the restore writes the list back: three names fit one macro, so Stakeout List 2 goes")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang; Fedfennel; Gruff Swiftbite",
    "and Stakeout List holds all of it")

SlashCmdList.STAKEOUT("remove Fedfennel")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang; Gruff Swiftbite", "the macro follows the change")
eq(WoW.macroBody("Stakeout List 2"), nil, "and the second macro is no longer needed")

-- Once restored, a macro event must not re-read a macro whose write is
-- still waiting for combat to end.
WoW.combat = true
SlashCmdList.STAKEOUT("remove Mother Fang")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang; Gruff Swiftbite", "in combat the macro is stale")
WoW.fire("UPDATE_MACROS")
eq(#StakeoutDB.npcList, 1, "a macro event in combat doesn't bring the removed name back")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Gruff Swiftbite", "combat ends: the macro catches up")

------------------------------------------------------------
-- Macros that load after PLAYER_LOGIN, after an early empty update
-- (PR #12 review, P2)
------------------------------------------------------------
fresh()
local T2 = WoW.loadAddon()
eq(#StakeoutDB.npcList, 0, "no macro at login yet")
WoW.fire("UPDATE_MACROS")                     -- an early update: still nothing
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang")
WoW.fire("UPDATE_MACROS")                     -- the load
eq(StakeoutDB.npcList[1], "Mother Fang", "an early empty update doesn't use up the restore")
eq(T2.macroMode(), true, "and macro mode is on")
-- A late restore must end the listening too, or the stale-macro case returns.
WoW.combat = true
SlashCmdList.STAKEOUT("remove Mother Fang")
WoW.fire("UPDATE_MACROS")
eq(#StakeoutDB.npcList, 0, "after a late restore, a macro event in combat doesn't bring a removed name back")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")

------------------------------------------------------------
-- A player's same-named macro listed first doesn't hide ours
-- (PR #12 review, P1: GetMacroIndexByName returns only one of them)
------------------------------------------------------------
fresh()
WoW.SetMacro("Stakeout List", "/cast Hunter's Mark")
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Hidden Rare")
local T3 = WoW.loadAddon()
eq(StakeoutDB.npcList[1], "Hidden Rare", "ours is found behind the player's macro of the same name")
eq(T3.macroMode(), true, "macro mode is on")
eq(WoW.macros[1].body, "/cast Hunter's Mark", "the player's macro is untouched")

-- A player's own export macro (no marker) is not read as ours.
fresh()
WoW.SetMacro("Stakeout List", "/stakeout add Pasted By Hand")
local T4 = WoW.loadAddon()
eq(#StakeoutDB.npcList, 0, "a player's export macro isn't restored as ours")
eq(T4.macroMode(), false, "and doesn't turn macro mode on")

------------------------------------------------------------
-- /code-review findings on PR #12
------------------------------------------------------------

-- 1. Macros load late: no misleading notice before they arrive, and a
--    `/stakeout macro on` typed before they load doesn't lose the list.
fresh()
WoW.loadAddon()
check(not WoW.chatText():find("/stakeout macro on", 1, true),
    "macros not loaded yet: the notice waits instead of offering a macro that may be on its way")
SlashCmdList.STAKEOUT("macro on")                 -- typed before the real macro loads
eq(#WoW.macros, 0, "macro on waits for the macros: no early twin is created")
check(WoW.chatText():find("as soon as they have", 1, true), "and says it will turn on once they load")
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang; Fedfennel")   -- the real one arrives
WoW.fire("UPDATE_MACROS")
eq(WoW.macroCount("Stakeout List"), 1, "the real macro is adopted, not twinned")
eq(#StakeoutDB.npcList, 2, "and its list restored")
-- Follow-up review, P2: a removal must stick (a stale twin used to bring it back).
SlashCmdList.STAKEOUT("remove Mother Fang")
eq(#StakeoutDB.npcList, 1, "a removal after the load sticks")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Fedfennel", "in the macro too")

-- A player with no macros at all: `macro on` waits for the 15 s fallback.
fresh()
WoW.loadAddon()
SlashCmdList.STAKEOUT("macro on")
eq(#WoW.macros, 0, "no macros reported yet: waiting")
WoW.flushTimers()
eq(WoW.macroBody("Stakeout List"), MARK, "the fallback turns it on")

-- Follow-up review on e32d859: the macros become known during combat. The
-- waiting `macro on` must survive combat, not be refused and dropped.
fresh()
WoW.loadAddon()
SlashCmdList.STAKEOUT("macro on")
WoW.combat = true
WoW.flushTimers()                                 -- macros known, but in combat
eq(#WoW.macros, 0, "in combat: still waiting")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
eq(WoW.macroBody("Stakeout List"), MARK, "combat ends: the waiting macro on is carried out")

-- A player who has macros, none of them ours: the notice comes once macros
-- are known loaded, and the listening stops.
fresh()
WoW.SetMacro("Heal", "/cast Heal")
WoW.loadAddon()
check(WoW.chatText():find("/stakeout macro on", 1, true), "macros loaded, none ours: the notice is shown at login")
WoW.chat = {}
WoW.fire("UPDATE_MACROS")
check(not WoW.chatText():find("/stakeout macro on", 1, true), "only once")

-- 2. Names added before a late restore are written into the macro.
fresh()
WoW.loadAddon()
SlashCmdList.STAKEOUT("add Pasted Rare")          -- before the macros load: macro mode still off
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang")
WoW.fire("UPDATE_MACROS")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Pasted Rare; Mother Fang",
    "the restore writes back names added before it")

-- 5. A too-long name in a macro isn't restored (it could never fit back).
fresh()
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add " .. string.rep("z", 150) .. "; Mother Fang")
WoW.loadAddon()
eq(#StakeoutDB.npcList, 1, "an over-long name from a macro is skipped")
eq(StakeoutDB.npcList[1], "Mother Fang", "the rest is restored")
check(#WoW.macroBody("Stakeout List") <= 255, "and the macro written back fits")

------------------------------------------------------------
-- #110: edits made while the macros are still loading. The saved list is
-- there first; the macro, arriving later, holds the list as it was at login.
-- The player's removals, clears and `macro on/off` come after it, in order.
------------------------------------------------------------
local function lateLogin(saved)
    fresh()
    local t = WoW.loadAddon({ savedDB = { svLoadCheck = 3, npcList = saved } })
    eq(#WoW.macros, 0, "the macros haven't loaded yet")
    return t
end
local function macrosArrive(body)
    WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add " .. body)
    WoW.fire("UPDATE_MACROS")
end
local function listed(name)
    for _, n in ipairs(StakeoutDB.npcList) do if n == name then return true end end
    return false
end

-- Remove: the name stays removed, in the list and in the macro.
local R = lateLogin({ "Mother Fang", "Fedfennel" })
SlashCmdList.STAKEOUT("remove Mother Fang")
check(WoW.chatText():find("Removed:", 1, true), "the removal is confirmed")
macrosArrive("Mother Fang; Fedfennel")
check(not listed("Mother Fang"), "#110: a name removed before the macros load doesn't come back")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Fedfennel", "and the macro loses it too")
eq(R.macroMode(), true, "the macro is still adopted")
-- Those edits were about the macro at login. A backup adopted later in the
-- session (`macro on` finding one of ours) is merged whole, as before.
SlashCmdList.STAKEOUT("macro off")
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang")
SlashCmdList.STAKEOUT("macro on")
check(listed("Mother Fang"), "after the login merge, an early removal no longer filters a macro adopted later")
-- Only that edit: a name the player didn't touch still comes back.
lateLogin({})
SlashCmdList.STAKEOUT("add Gruff Swiftbite")
SlashCmdList.STAKEOUT("remove Gruff Swiftbite")
macrosArrive("Mother Fang; Gruff Swiftbite")
eq(StakeoutDB.npcList[1], "Mother Fang", "an untouched name in the macro is restored")
check(not listed("Gruff Swiftbite"), "a removed one isn't")
-- In any capitals (#86): the removal folds like the list does.
lateLogin({ "Mother Fang" })
SlashCmdList.STAKEOUT("remove MOTHER FANG")
macrosArrive("Mother Fang")
eq(#StakeoutDB.npcList, 0, "a removal typed in other capitals keeps the macro's spelling out")
-- Remove, then add again: the add is the later edit, so the name stays, once.
lateLogin({ "Mother Fang" })
SlashCmdList.STAKEOUT("remove Mother Fang")
SlashCmdList.STAKEOUT("add Mother Fang")
macrosArrive("Mother Fang")
eq(#StakeoutDB.npcList, 1, "removed then re-added: listed once")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang", "and kept in the macro")

-- Codex on #125: login ends without a macro of ours (the player has others),
-- then a clear or removal, then a saved backup adopted with `macro on`: it is
-- merged whole, not emptied by the clear.
fresh()
WoW.SetMacro("Heal", "/cast Heal")
local A = WoW.loadAddon({ savedDB = { svLoadCheck = 3, npcList = { "Mother Fang" } } })
WoW.fire("UPDATE_MACROS")                         -- loaded, none ours: the login restore is over
SlashCmdList.STAKEOUT("clear")
SlashCmdList.STAKEOUT("add Fedfennel")
SlashCmdList.STAKEOUT("remove Fedfennel")
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang; Fedfennel")
SlashCmdList.STAKEOUT("macro on")
eq(A.macroMode(), true, "the backup is adopted")
check(listed("Mother Fang") and listed("Fedfennel"), "a clear or removal after login doesn't filter an adopted backup")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang; Fedfennel", "and it isn't rewritten empty")
-- The same with no UPDATE_MACROS after login (the macros were there at
-- PLAYER_LOGIN): a `macro on` typed by the player adopts whole too.
fresh()
WoW.SetMacro("Heal", "/cast Heal")
WoW.loadAddon({ savedDB = { svLoadCheck = 3, npcList = { "Mother Fang" } } })
SlashCmdList.STAKEOUT("clear")
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mother Fang")
SlashCmdList.STAKEOUT("macro on")
check(listed("Mother Fang"), "a backup adopted by the player's own macro on is merged whole")

-- Clear: nothing from the macro comes back.
local C = lateLogin({ "Mother Fang", "Fedfennel" })
SlashCmdList.STAKEOUT("clear")
macrosArrive("Mother Fang; Fedfennel")
eq(#StakeoutDB.npcList, 0, "#110: a list cleared before the macros load stays empty")
eq(WoW.macroBody("Stakeout List"), MARK, "and the macro is emptied (it stays, as the setting)")
eq(C.macroMode(), true, "macro mode stays on")
-- Clear, then add: only the added name.
lateLogin({ "Mother Fang" })
SlashCmdList.STAKEOUT("clear")
SlashCmdList.STAKEOUT("add Gruff Swiftbite")
macrosArrive("Mother Fang; Fedfennel")
eq(#StakeoutDB.npcList, 1, "clear then add: one name")
eq(StakeoutDB.npcList[1], "Gruff Swiftbite", "the one added after the clear")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Gruff Swiftbite", "and the macro holds just it")

-- Macro off: the backup ends up disabled and deleted.
local O = lateLogin({ "Mother Fang" })
WoW.SetMacro("Stakeout List", "/cast Hunter's Mark")      -- a player's own macro of that name
WoW.chat = {}
SlashCmdList.STAKEOUT("macro off")
check(WoW.chatText():find("as soon as they have", 1, true), "#110: macro off before the macros load says it waits")
check(not WoW.chatText():find("were deleted", 1, true), "...rather than claiming the macros were deleted")
macrosArrive("Mother Fang; Fedfennel")
eq(O.macroMode(), false, "macro off stays off when the old macro arrives")
eq(WoW.macroCount("Stakeout List"), 1, "our macro is deleted")
eq(WoW.macros[1].body, "/cast Hunter's Mark", "and the player's own macro of that name is untouched")
check(listed("Fedfennel"), "the macro's names are still merged: they were the list at login")
check(WoW.chatText():find("were deleted", 1, true), "the deletion is confirmed when it happens")
SlashCmdList.STAKEOUT("add Gruff Swiftbite")
eq(WoW.macroCount("Stakeout List"), 1, "with macro mode off, a later edit writes no macro")

-- The same with no saved settings (no sentinel, Codex on #130): the backup's
-- names are merged and said, and no "no saved settings" notice follows them.
fresh()
local NS = WoW.loadAddon()
SlashCmdList.STAKEOUT("macro off")
WoW.chat = {}
macrosArrive("Mother Fang; Fedfennel")
WoW.flushTimers()
eq(NS.macroMode(), false, "#118: no sentinel, macro off queued: the backup isn't adopted")
check(listed("Mother Fang") and WoW.chatText():find("Restored 2 NPCs", 1, true), "...its names are merged and said")
check(not WoW.chatText():find("No saved settings", 1, true), "...and no settings notice follows: " .. WoW.chatText())
-- No saved settings and no backup, a name added before the fallback: the
-- notice says what happened without claiming an empty list.
fresh()
WoW.loadAddon()
SlashCmdList.STAKEOUT("add Gruff Swiftbite")
WoW.chat = {}
WoW.flushTimers()
check(WoW.chatText():find("No saved settings for this character", 1, true), "#118: no backup: the notice")
check(not WoW.chatText():find("empty", 1, true), "...with no claim that the list is empty: " .. WoW.chatText())

-- On, then off: off wins. Off, then on: on wins.
local OO = lateLogin({})
SlashCmdList.STAKEOUT("macro on")
SlashCmdList.STAKEOUT("macro off")
macrosArrive("Mother Fang")
eq(OO.macroMode(), false, "on then off before the load: off")
eq(WoW.macroBody("Stakeout List"), nil, "and no Stakeout List macro is left")
local ON = lateLogin({})
SlashCmdList.STAKEOUT("macro off")
SlashCmdList.STAKEOUT("macro on")
macrosArrive("Mother Fang")
eq(ON.macroMode(), true, "off then on before the load: on")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang", "the macro is adopted")

-- Off, and the macros load in combat: deleted when it ends, never written.
local OC = lateLogin({ "Mother Fang" })
SlashCmdList.STAKEOUT("macro off")
WoW.combat = true
macrosArrive("Mother Fang")
eq(OC.macroMode(), false, "in combat: macro mode isn't turned on by the arriving macro")
eq(WoW.macroCount("Stakeout List"), 1, "and the macro waits for combat to end")
SlashCmdList.STAKEOUT("remove Mother Fang")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang", "an edit in combat writes nothing")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
eq(WoW.macroCount("Stakeout List"), 0, "combat ends: our macro is deleted")
eq(OC.macroMode(), false, "and macro mode stays off")

-- A removal, and the macros load in combat: merged under the removal, and
-- written when combat ends.
lateLogin({ "Mother Fang", "Fedfennel" })
SlashCmdList.STAKEOUT("remove Mother Fang")
WoW.combat = true
macrosArrive("Mother Fang; Fedfennel")
check(not listed("Mother Fang"), "macros loaded in combat: the removal still holds")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Mother Fang; Fedfennel", "the write waits for combat")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
eq(WoW.macroBody("Stakeout List"), MARK .. "\n/stakeout add Fedfennel", "combat ends: the macro drops it")

-- Off, the 15 s fallback passes with no macros, then ours loads late: it is
-- still deleted, not adopted.
local OL = lateLogin({})
SlashCmdList.STAKEOUT("macro off")
WoW.flushTimers()
eq(OL.macroMode(), false, "the fallback carries out the off")
macrosArrive("Mother Fang")
eq(OL.macroMode(), false, "a macro of ours arriving after the fallback doesn't turn it back on")
eq(WoW.macroCount("Stakeout List"), 0, "and it is deleted")
eq(StakeoutDB.npcList[1], "Mother Fang", "its names are merged")

------------------------------------------------------------
-- #124: one line per name. A list from an older SavedVariables file can hold
-- a name with a line break (or a ";"); it is left out of the backup and the
-- export alone, and every other name round-trips.
------------------------------------------------------------
local VALID = { "Mor'Ladim", "\195\137lise Gr\195\162ce-\195\150", "Kurzen's Agent (Elite)", "Fedfennel" }
local MIXED = { VALID[1], "Mother\nFang", VALID[2], "Semi;colon", VALID[3], "Tab\tbed", VALID[4], "Bell\7" }
fresh()
WoW.SetMacro("Heal", "/cast Heal")                -- macros loaded: none ours
local N = WoW.loadAddon({ savedDB = { svLoadCheck = 3, npcList = MIXED } })
SlashCmdList.STAKEOUT("macro on")
eq(N.macroMode(), true, "macro on with the mixed list")
local bodies = {}
for _, m in ipairs(WoW.macros) do
    if m.body:sub(1, #MARK + 1) == MARK .. "\n" or m.body == MARK then
        bodies[#bodies + 1] = m
        local lines = {}
        for line in (m.body .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
        eq(#lines, 2, m.name .. ": its marker and one add line, nothing more")
        eq(lines[1], MARK, m.name .. ": the marker first")
        eq(lines[2]:sub(1, 14), "/stakeout add ", m.name .. ": then the add line")
        check(not lines[2]:find("%c"), m.name .. ": with no control character in it")
    end
end
eq(#bodies, 1, "the valid names fit one backup macro")
eq(#StakeoutDB.npcList, #MIXED, "the list itself is left as it is")

-- The export box: only add lines (and the blank lines between them).
WoW.chat = {}
SlashCmdList.STAKEOUT("export")
local exported = {}
for line in (StakeoutExportFrame.eb:GetText() .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
        eq(line:sub(1, 14), "/stakeout add ", "every export line is an add line: " .. line)
        for _, n in ipairs(N.ParseNames(line:sub(15))) do exported[#exported + 1] = n end
    end
end
eq(#exported, #VALID, "the export holds the valid names")
for i, n in ipairs(VALID) do eq(exported[i], n, "export, in order: " .. n) end

-- Restoring the backup in a new session reproduces every valid name.
local saved = {}
for _, m in ipairs(bodies) do saved[#saved + 1] = { name = m.name, body = m.body } end
fresh()
for _, m in ipairs(saved) do WoW.SetMacro(m.name, m.body) end
WoW.loadAddon()
eq(#StakeoutDB.npcList, #VALID, "the restore brings back the valid names, no more")
for i, n in ipairs(VALID) do eq(StakeoutDB.npcList[i], n, "restored, in order: " .. n) end

-- Typed or pasted: the bad entry is refused alone, with a message.
fresh()
WoW.loadAddon()
WoW.chat = {}
SlashCmdList.STAKEOUT("add Mor'Ladim; Bad\nName; Tab\tbed; \195\137lise")
eq(#StakeoutDB.npcList, 2, "the two valid names are added")
eq(StakeoutDB.npcList[2], "\195\137lise", "accents included")
check(WoW.chatText():find("Not an NPC name", 1, true), "the others are refused with a message")
check(WoW.chatText():find("Bad Name", 1, true), "showing the name on one line")
check(not WoW.chatText():find("Bad\nName", 1, true), "never with its line break")
-- Codex on #126: an over-long entry with an early line break is refused as
-- too long, and shown on one line as well.
WoW.chat = {}
SlashCmdList.STAKEOUT("add Long\nStart " .. string.rep("x", 120) .. "; Fedfennel")
eq(StakeoutDB.npcList[3], "Fedfennel", "the valid name beside it is added")
check(WoW.chatText():find("Too long", 1, true), "the long one is refused as too long")
check(WoW.chatText():find("Long Start", 1, true), "shown on one line")
for _, msg in ipairs(WoW.chat) do
    check(not msg:find("%c"), "no control character reaches a chat message: " .. msg:gsub("%c", "?"))
end

-- A macro line holding a control character (a hand-edited backup) restores
-- the rest of its names.
fresh()
WoW.SetMacro("Stakeout List", MARK .. "\n/stakeout add Mor'Ladim; Bell\7; Fedfennel")
WoW.loadAddon()
eq(#StakeoutDB.npcList, 2, "a control character in a macro name: that name alone is skipped")
eq(StakeoutDB.npcList[2], "Fedfennel", "the next one is restored")

done("test_macros_login")
