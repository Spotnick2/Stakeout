------------------------------------------------------------
-- test_quests_detect.lua - how Quests.lua matches the units the core sees
-- (#24, phase 2): by NPC ID, by name, by the name rule without a provider,
-- and the "other quest units" fallback; rows from what the quest wants, never
-- the unit's colour; secret values; the sighting lifecycle; and living next
-- to the watch list (rescans, resets, dedupe).
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
local H = dofile("tests/harness.lua")

local T, ns = WoW.loadAddon({ savedDB = { questTargets = true } })
local Q = ns.quests
local QT = Q._test
WoW.flushTimers()

local function row(type, text, finished) return { type = type, text = text, finished = finished or false } end
local function guid(id, spawn) return string.format("Creature-0-1-2-3-%d-%s", id, spawn or "A") end
local function shown()
    local out = {}
    for _, b in ipairs(T.buttons) do if b._shown then out[#out + 1] = b.npcName end end
    table.sort(out)
    return table.concat(out, ",")
end
local function button(name)
    for _, b in ipairs(T.buttons) do if b._shown and b.npcName == name then return b end end
end
local function clean()
    for k in pairs(T.detected) do T.detected[k] = nil end
    for k in pairs(T.announced) do T.announced[k] = nil end
    WoW.units, WoW.chat, WoW.sounds, WoW.combat = {}, {}, {}, false
    WoW.questLog, WoW.questLogHidden = {}, nil
    ns.questData = nil
    if StakeoutDB.questOther then Q.SetOther(false) end
    WoW.flushTimers()
    Q.Rebuild()
    -- Nothing lingers from the last case.
    for _, m in pairs(QT.members) do m.lastSeen = nil end
    WoW.advance(ns.core.LINGER + 1)
    Q.Tick()
end
local function plate(token, info)
    info.plate = true
    WoW.SetUnit(token, info)
    WoW.fire("NAME_PLATE_UNIT_ADDED", token)
end

eq(type(ns.quests.OnUnit), "function", "Quests.lua sets ns.quests")
eq(QT.NpcIdFromGuid("Creature-0-6782-1-2-3103-C322B76B08"), 3103, "the NPC ID of a plain creature GUID")
eq(QT.NpcIdFromGuid("Player-1-0ABC"), nil, "a player GUID has none")
eq(QT.NpcIdFromGuid(WoW.SECRET), nil, "a secret GUID has none, and isn't touched")

------------------------------------------------------------
-- No provider: the name rule (the Questie-less subset)
------------------------------------------------------------
clean()
WoW.questLog = { { questID = 96821, title = "Legging It", rows = {
    row("monster", "0/6 Ridgeshade Creeper slain"),
    row("item", "0/8 Crawler Mucus"),
    row("monster", "6/6 Makrura Clacker slain", true),
} } }
Q.Rebuild()
plate("nameplate1", { name = "Ridgeshade Creeper", guid = guid(3112), attackable = true })
plate("nameplate2", { name = "Crawler", guid = guid(3106), attackable = true })         -- in an item row only
plate("nameplate3", { name = "Makrura Clacker", guid = guid(3103), attackable = true }) -- its row is finished
plate("nameplate4", { name = "Boar", guid = guid(3098), attackable = true })            -- not in any row
eq(shown(), "Ridgeshade Creeper", "a seen unit named in an unfinished monster row gets a button; nothing else")
check(QT.members["n:Ridgeshade Creeper"], "...as a name member, objKey n:<name>")
check(not button("Ridgeshade Creeper").friendly, "...a mob")
eq(next(StakeoutDB.questMutes or {}), nil, "seeing writes no setting")

-- A neutral (reaction 4) crawler that a kill objective wants is a mob.
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106), attackable = true, reaction = 4 })
check(button("Pygmy Surf Crawler") and not button("Pygmy Surf Crawler").friendly,
    "a neutral (yellow) kill mob goes in the mob row")
local code = (assert(io.open("Quests.lua")):read("*a")):gsub("%-%-[^\n]*", "")
check(not code:find("UnitReaction", 1, true), "Quests.lua never reads UnitReaction")
check(not code:find("TargetUnit", 1, true) and not code:find("SetRaidTarget", 1, true),
    "...nor the forbidden TargetUnit or SetRaidTarget")

------------------------------------------------------------
-- The "other quest units" fallback: off by default
------------------------------------------------------------
clean()
eq(StakeoutDB.questOther, false, "other quest units are off by default")
plate("nameplate1", { name = "Venomtail Raptor", guid = guid(3254), related = true, attackable = true })
eq(shown(), "", "off: a related unit matching no objective gets nothing")
Q.SetOther(true)
WoW.flushTimers()
eq(shown(), "Venomtail Raptor", "on: it gets a button (rescan after the rebuild)")
check(not button("Venomtail Raptor").friendly, "attackable: the mob row (UnitCanAttack)")
check(QT.members["o:Venomtail Raptor"].other, "...ref-less")
plate("nameplate2", { name = "Gornek", guid = guid(3143), related = true, attackable = false })
check(button("Gornek") and button("Gornek").friendly, "not attackable: the NPC row")
plate("nameplate3", { name = "Sly Mob", guid = guid(9), related = WoW.SECRET, attackable = true })
eq(button("Sly Mob"), nil, "a secret relatedness is not related")
plate("nameplate4", { name = "Unrelated", guid = guid(10), related = false, attackable = true })
eq(button("Unrelated"), nil, "an unrelated unit gets nothing")
-- Re-checked after every rebuild.
WoW.units.nameplate1.related = false
Q.Rebuild()
eq(button("Venomtail Raptor"), nil, "no longer related after a rebuild: dropped")
check(button("Gornek"), "...the one still related stays")
-- An objective wins over the fallback, and ranks before it.
WoW.questLog = { { questID = 2, title = "Gornek", rows = { row("monster", "0/1 Gornek slain") } } }
Q.Rebuild()
eq(QT.members["o:Gornek"], nil, "a unit an objective now names is no longer an other quest unit")
check(QT.members["n:Gornek"], "...it's that objective's")
Q.SetOther(false)
WoW.flushTimers()
eq(QT.members["o:Gornek"], nil, "turning the fallback off drops its units")

------------------------------------------------------------
-- With a provider: by NPC ID, then by name
------------------------------------------------------------
clean()
local data = { objectives = {}, droppers = {}, names = {}, finishedBy = {} }
local provider = {
    Objectives = function(id) return data.objectives[id] end,
    ItemDroppers = function(id) return data.droppers[id] end,
    NpcName = function(id) return data.names[id] end,
    FinishedBy = function(id) return data.finishedBy[id] end,
}
ns.questData = provider
WoW.questLog = { { questID = 97223, title = "Bloodtalon Matriarch", rows = { row("item", "0/1 Bloodtalon Matriarch Eggs") } },
                 { questID = 823, title = "Report to Orgnil", rows = {}, complete = true } }
data.objectives[97223] = { { kind = "item", id = 277128, name = "Bloodtalon Martriarch Eggs" } }
data.objectives[823] = {}
data.droppers[277128] = { 3247 }
data.names[3247] = "Bloodtalon Matriarch"   -- the provider's spelling
data.finishedBy[823] = { 3142 }
data.names[3142] = "Orgnil Soulscar"
Q.Rebuild()
plate("nameplate1", { name = "Bloodtalon Matriarch ", guid = guid(3247), attackable = true })
eq(shown(), "Bloodtalon Matriarch ", "matched by NPC ID; the observed name is what /targetexact uses")
eq(button("Bloodtalon Matriarch ") and button("Bloodtalon Matriarch "):GetAttribute("macrotext2"),
    "/cleartarget\n/targetexact Bloodtalon Matriarch ", "...in the macro")
-- A secret GUID: matched by the provider's name instead.
WoW.SetUnit("target", { name = "Orgnil Soulscar", secretGuid = true, attackable = false })
WoW.fire("PLAYER_TARGET_CHANGED")
check(button("Orgnil Soulscar") and button("Orgnil Soulscar").friendly,
    "an unreadable GUID falls back to the name; a turn-in is an NPC")
eq(button("Orgnil Soulscar"):GetAttribute("macrotext2"), "/cleartarget\n/targetexact Orgnil Soulscar",
    "...whose left click has no /cleartarget [dead]")

------------------------------------------------------------
-- Secret names and GUIDs are never compared
------------------------------------------------------------
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", secretName = true, guid = guid(3106) })
eq(shown(), "", "a secret name is no sighting")
local ok, err = pcall(Q.OnUnit, "nameplate2", true, WoW.SECRET, WoW.SECRET)
check(ok, "a secret passed straight in is not touched (" .. tostring(err) .. ")")
eq(QT.holders.nameplate2 and next(QT.holders.nameplate2), nil, "...and holds nothing")
ok, err = pcall(Q.OnUnitDied, WoW.SECRET)
check(ok, "a secret death GUID is not touched (" .. tostring(err) .. ")")
ok, err = pcall(Q.OnPlateRemoved, WoW.SECRET)
check(ok, "nor a secret plate token (" .. tostring(err) .. ")")
plate("nameplate3", { name = "Pygmy Surf Crawler", secretGuid = true })
eq(shown(), "Pygmy Surf Crawler", "a secret GUID with a plain name still matches by name")
WoW.units.nameplate4 = { name = "X", throws = true, plate = true }
ok = pcall(WoW.fire, "NAME_PLATE_UNIT_ADDED", "nameplate4")
check(ok, "a unit whose reads throw breaks nothing")

------------------------------------------------------------
-- The sighting lifecycle: visible, lingering LINGER s, over at a death
------------------------------------------------------------
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
local m = QT.members["n:Pygmy Surf Crawler"]
eq(m.tier, 3, "on a plate: visible")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(m.tier, 2, "plate gone: lingering")
eq(shown(), "Pygmy Surf Crawler", "...the button stays")
WoW.advance(ns.core.LINGER - 1)
WoW.ticker.fn()
eq(shown(), "Pygmy Surf Crawler", "still there just inside LINGER")
WoW.advance(2)
WoW.ticker.fn()
eq(shown(), "", "gone after LINGER")
eq(QT.members["n:Pygmy Surf Crawler"], nil, "a name member goes with its sighting")

plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
WoW.fire("UNIT_DIED", guid(3106, "1"))
eq(shown(), "", "its death ends the sighting at once, plate or not")
-- Two of the name: one death doesn't end the other's.
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
plate("nameplate2", { name = "Pygmy Surf Crawler", guid = guid(3106, "2"), attackable = true })
WoW.units.nameplate1 = nil
WoW.fire("UNIT_DIED", guid(3106, "1"))
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(shown(), "Pygmy Surf Crawler", "the other one's plate keeps it")
-- An old GUID doesn't outlive its sighting (Codex on #45): crawler 1 seen
-- and gone out of sight, crawler 2 seen past LINGER, then 2 dies.
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
plate("nameplate2", { name = "Pygmy Surf Crawler", guid = guid(3106, "2"), attackable = true })
WoW.advance(ns.core.LINGER + 1)
WoW.ticker.fn()
WoW.units.nameplate2 = nil
WoW.fire("UNIT_DIED", guid(3106, "2"))
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
eq(shown(), "", "the one in sight dies: over at once, whatever was seen before it")
-- The same, with the death between ticks: the first one's GUID has expired
-- by time but no tick has run since (Codex on #45).
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
plate("nameplate2", { name = "Pygmy Surf Crawler", guid = guid(3106, "2"), attackable = true })
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
WoW.advance(ns.core.LINGER + 0.5)
WoW.units.nameplate2 = nil
WoW.fire("UNIT_DIED", guid(3106, "2"))
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
eq(shown(), "", "a death between ticks: the expired GUID doesn't keep it")
-- A death while it lingers still ends it at once (its GUID outlives the plate
-- for LINGER, Codex on #45).
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(shown(), "Pygmy Surf Crawler", "out of sight: lingering")
WoW.fire("UNIT_DIED", guid(3106, "1"))
eq(shown(), "", "killed while it lingers: over at once")
-- A plate reused for another one of the name, with no removal in between:
-- the first one's GUID departs then, and expires after LINGER.
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "2"), attackable = true })
WoW.advance(ns.core.LINGER + 1)
WoW.ticker.fn()
WoW.units.nameplate1 = nil
WoW.fire("UNIT_DIED", guid(3106, "2"))
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(shown(), "", "the second one dies: over at once, the reused plate's first GUID long expired")
-- Partial reads (a collapsed header) keep the quests they missed, read again
-- by ID so their progress stays current (Codex on #45).
clean()
local crawlers = { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } }
WoW.questLog = { crawlers }
Q.Rebuild()
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106, "1"), attackable = true })
eq(shown(), "Pygmy Surf Crawler", "a crawler in sight has its button")
WoW.questLog, WoW.questLogHidden = {}, { crawlers }
Q.Rebuild()
eq(shown(), "Pygmy Surf Crawler", "its quest hidden under a collapsed header: the button stays")
crawlers.rows[1] = row("monster", "6/6 Pygmy Surf Crawler slain", true)
Q.Rebuild()
eq(shown(), "", "the hidden quest's objective finishes: the button goes")
crawlers.rows[1] = row("monster", "5/6 Pygmy Surf Crawler slain")
Q.Rebuild()
eq(shown(), "Pygmy Surf Crawler", "unfinished again (still hidden): the crawler in sight is back")
WoW.questLogHidden = { { questID = 2, title = "Another hidden", rows = {} } }
Q.Rebuild()
eq(shown(), "", "turned in while hidden (the read still partial): it goes at once")
eq(#Q.QuestList(), 0, "...and leaves the quest list, though the read was partial")
WoW.questLogHidden = nil
WoW.questLog = { crawlers }
Q.Rebuild()
eq(shown(), "Pygmy Surf Crawler", "back in the shown rows: its button returns")
WoW.questLog = {}
Q.Rebuild()
eq(shown(), "", "a whole read without the quest: it goes")

-- #112: a same-name creature whose plain GUID names another NPC ID is not the
-- quest's. Hunt off, only A (3247) wanted.
clean()
ns.questData = provider
data.objectives[50] = { { kind = "creature", id = 3247, name = "Bloodtalon Matriarch" } }
data.names[3247] = "Bloodtalon Matriarch"
WoW.questLog = { { questID = 50, title = "Matriarch", rows = { row("monster", "0/1 Bloodtalon Matriarch slain") } } }
Q.Rebuild()
plate("nameplate1", { name = "Bloodtalon Matriarch", guid = guid(3247, "1"), attackable = true })
eq(shown(), "Bloodtalon Matriarch", "A itself: its button")
check(Q.ToggleAlert("Bloodtalon Matriarch"), "...and its alert armed")
WoW.units.nameplate1 = nil
WoW.fire("UNIT_DIED", guid(3247, "1"))
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
WoW.advance(ns.core.LINGER + 1)
Q.Tick()
eq(shown(), "", "A died: no button")
WoW.chat = {}
plate("nameplate2", { name = "Bloodtalon Matriarch", guid = guid(9999, "1"), attackable = true })
eq(shown(), "", "#112: same-name B, its GUID naming NPC 9999: no button for A")
check(not WoW.chatText():find("Detected:", 1, true), "...and no alert")
Q.Tick()
eq(shown(), "", "the next tick agrees")
plate("nameplate3", { name = "Bloodtalon Matriarch", guid = guid(3247, "2"), attackable = true })
eq(shown(), "Bloodtalon Matriarch", "A's respawn: the button")
check(WoW.chatText():find("Detected: Bloodtalon Matriarch", 1, true), "...and the alert")
-- With B's GUID unreadable, the name decides, as before.
WoW.units.nameplate3 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate3")
WoW.advance(ns.core.LINGER + 1)
Q.Tick()
plate("nameplate4", { name = "Bloodtalon Matriarch", secretGuid = true, attackable = true })
eq(shown(), "Bloodtalon Matriarch", "an unreadable GUID: matched by the name")
Q.ToggleAlert("Bloodtalon Matriarch")
WoW.units.nameplate4 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate4")

-- #115: a cold start with a collapsed header. Quest targets turned on with no
-- earlier read: the quests under it are found by opening the header for the
-- read, which closes it again after.
local function coldStart(log)
    Q.SetEnabled(false)                            -- forgets the last read
    WoW.questLog, WoW.questHeaderCalls = log, {}
    Q.SetEnabled(true)
    WoW.flushTimers()
end
local function headerLog()
    return {
        { header = true, title = "Durotar", sortKey = 1 },
        { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } },
        { header = true, title = "The Barrens", sortKey = 2, collapsed = true },
        { questID = 2, title = "Muted", rows = { row("monster", "0/6 Bristleback Hunter slain") } },
        { questID = 3, title = "Quilboar", rows = { row("monster", "0/6 Razormane Quilboar slain") } },
        { header = true, title = "Mulgore", sortKey = 3, collapsed = true },   -- an empty one, collapsed
    }
end
clean()
StakeoutDB.questMutes = { q2 = true }
local log115 = headerLog()
coldStart(log115)
plate("nameplate1", { name = "Razormane Quilboar", guid = guid(3111), attackable = true })
eq(shown(), "Razormane Quilboar", "#115: a quest under a header collapsed before the first read is found")
eq(table.concat(WoW.questHeaderCalls, ","), "expand Mulgore,expand The Barrens,collapse Mulgore,collapse The Barrens",
    "every collapsed header opened for the read, from the last up, and closed again")
eq(log115[3].collapsed and log115[6].collapsed and not log115[1].collapsed, true, "the player's header state is kept")
plate("nameplate2", { name = "Bristleback Hunter", guid = guid(3112), attackable = true })
eq(shown(), "Razormane Quilboar", "a muted quest found that way stays muted")
eq(StakeoutDB.questMutes.q2, true, "...and its mute is kept")
-- Its QUEST_LOG_UPDATE, and later ones, don't open them again: the quests are
-- known now, read again by ID.
WoW.fire("QUEST_LOG_UPDATE")
WoW.flushTimers()
eq(#WoW.questHeaderCalls, 4, "the next rebuild opens nothing")
eq(shown(), "Razormane Quilboar", "...and keeps the quest")
-- A quest accepted under the collapsed header: the count changes, so it is
-- opened again for the read.
table.insert(log115, 6, { questID = 4, title = "Harpies", rows = { row("monster", "0/6 Witchwing Harpy slain") } })
WoW.fire("QUEST_ACCEPTED", 4)
WoW.flushTimers()
plate("nameplate3", { name = "Witchwing Harpy", guid = guid(3276), attackable = true })
check(shown():find("Witchwing Harpy", 1, true), "a quest accepted while its header is collapsed is found")
eq(log115[3].collapsed, true, "...and the header is closed again")
-- A quest abandoned and another accepted under the same collapsed header:
-- back to the same count, but not the same log, so it is opened again (Codex
-- on #128).
clean()
StakeoutDB.questMutes = {}
local logS = headerLog()
coldStart(logS)
eq(#WoW.questHeaderCalls, 4, "cold start: opened once")
table.remove(logS, 4)   -- quest 2
WoW.fire("QUEST_REMOVED", 2)
WoW.flushTimers()
eq(#WoW.questHeaderCalls, 4, "one abandoned: the rest are read by ID, nothing opened")
table.insert(logS, 5, { questID = 5, title = "Swapped", rows = { row("monster", "0/6 Kolkar Drudge slain") } })
WoW.fire("QUEST_ACCEPTED", 5)
WoW.flushTimers()
plate("nameplate1", { name = "Kolkar Drudge", guid = guid(3119), attackable = true })
check(shown():find("Kolkar Drudge", 1, true), "another accepted under it, back at the same count: found")
eq(#WoW.questHeaderCalls, 8, "...by opening the headers again")
-- The only hidden quest swapped for another: the read before the opening is
-- the same as the first time, (2, quest 1), so it can't tell them apart; the
-- whole read between, or the accept, ends the guard (Codex on #128).
local function soleLog()
    return {
        { header = true, title = "Durotar", sortKey = 1 },
        { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } },
        { header = true, title = "The Barrens", sortKey = 2, collapsed = true },
        { questID = 2, title = "Quilboar", rows = { row("monster", "0/6 Razormane Quilboar slain") } },
    }
end
for _, together in ipairs({ false, true }) do
    local what = together and "in one rebuild" or "a rebuild apart"
    clean()
    local logO = soleLog()
    coldStart(logO)
    eq(#WoW.questHeaderCalls, 2, "sole hidden quest (" .. what .. "): opened once")
    table.remove(logO, 4)
    WoW.fire("QUEST_REMOVED", 2)
    if not together then WoW.flushTimers() end
    logO[4] = { questID = 6, title = "Kolkar", rows = { row("monster", "0/6 Kolkar Drudge slain") } }
    WoW.fire("QUEST_ACCEPTED", 6)
    WoW.flushTimers()
    plate("nameplate1", { name = "Kolkar Drudge", guid = guid(3119), attackable = true })
    eq(shown(), "Kolkar Drudge", "...swapped for another under it, " .. what .. ": found")
    eq(#WoW.questHeaderCalls, 4, "...by opening the header again")
end
-- In combat nothing is opened; the fight's end alone rebuilds and does.
clean()
StakeoutDB.questMutes = {}
WoW.combat = true
local logC = headerLog()
coldStart(logC)
eq(#WoW.questHeaderCalls, 0, "in combat: no header is opened")
plate("nameplate1", { name = "Razormane Quilboar", guid = guid(3111), attackable = true })
eq(shown(), "", "...so the hidden quest's mob has no button yet")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
WoW.flushTimers()
eq(shown(), "Razormane Quilboar", "after combat, with no quest event, a rebuild finds it")
eq(logC[3].collapsed, true, "and leaves the header collapsed")
-- Off and on again with the same log (the same count): the read is cold
-- again, so the headers are opened again.
clean()
local logR = headerLog()
coldStart(logR)
coldStart(logR)
eq(#WoW.questHeaderCalls, 4, "turned off and on with the same quest count: the headers are opened again")
plate("nameplate1", { name = "Razormane Quilboar", guid = guid(3111), attackable = true })
eq(shown(), "Razormane Quilboar", "...and the hidden quest is found")
-- A read made whole by opening the headers prunes stale mutes, as a whole
-- read does; the hidden quests' mutes stay.
StakeoutDB.questMutes = { q2 = true, q77 = true }
coldStart(headerLog())
WoW.fire("QUEST_LOG_UPDATE")
WoW.flushTimers()
eq(StakeoutDB.questMutes.q77, nil, "a mute for a quest no longer in the log is pruned once the read is whole")
eq(StakeoutDB.questMutes.q2, true, "a hidden quest's mute is kept")
-- A counted quest the opened headers still don't show: opened once per
-- count, not at every QUEST_LOG_UPDATE the opening sends.
clean()
StakeoutDB.questMutes = {}
WoW.questLogHidden = { { questID = 88, title = "Nowhere", rows = {} } }
coldStart(headerLog())
eq(#WoW.questHeaderCalls, 4, "still short after opening them: one try")
WoW.fire("QUEST_LOG_UPDATE")
WoW.flushTimers()
WoW.fire("QUEST_LOG_UPDATE")
WoW.flushTimers()
eq(#WoW.questHeaderCalls, 4, "...and none at the QUEST_LOG_UPDATEs after it")
-- A client that can't find a hidden quest by ID once its header is closed
-- (Codex on #128): the update the opening sends reads the log it started
-- from, and doesn't open them again.
clean()
WoW.questIndexShownOnly = true
coldStart(headerLog())
eq(#WoW.questHeaderCalls, 4, "nil by ID: opened once")
for _ = 1, 3 do
    WoW.fire("QUEST_LOG_UPDATE")
    WoW.flushTimers()
end
eq(#WoW.questHeaderCalls, 4, "...and not again at each QUEST_LOG_UPDATE it causes")
WoW.questIndexShownOnly = nil
-- Put off in combat, then made whole by a removal before the fight ends: the
-- fight's end no longer rebuilds (Codex on #128).
clean()
WoW.combat = true
local logD = headerLog()
coldStart(logD)
eq(#WoW.questHeaderCalls, 0, "in combat: put off")
table.remove(logD, 5)   -- quest 3
table.remove(logD, 4)   -- quest 2
WoW.fire("QUEST_REMOVED", 3)
WoW.flushTimers()
WoW.combat = false
local reads, count = 0, C_QuestLog.GetNumQuestLogEntries
C_QuestLog.GetNumQuestLogEntries = function(...) reads = reads + 1 return count(...) end
WoW.fire("PLAYER_REGEN_ENABLED")
WoW.flushTimers()
C_QuestLog.GetNumQuestLogEntries = count
eq(reads, 0, "the log was whole again: the fight's end reads nothing")
eq(#WoW.questHeaderCalls, 0, "...and opens nothing")
WoW.questLog, WoW.questHeaderCalls, WoW.questLogHidden = {}, nil, nil
Q.Rebuild()

-- A stale token (a missed removal, a reused plate) is dropped by the tick.
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
plate("nameplate2", { name = "Pygmy Surf Crawler", guid = guid(3106, "2"), attackable = true })
WoW.units.nameplate2 = { name = "Boar", guid = guid(3098), plate = true }
WoW.ticker.fn()
eq(QT.members["n:Pygmy Surf Crawler"].tier, 2, "a plate now showing another unit no longer counts")
-- The target and the mouseover count, and stop counting when they change.
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
WoW.SetUnit("mouseover", { name = "Pygmy Surf Crawler", guid = guid(3106) })
WoW.fire("UPDATE_MOUSEOVER_UNIT")
eq(QT.members["n:Pygmy Surf Crawler"].tier, 3, "under the mouse: visible")
WoW.SetUnit("mouseover", nil)
WoW.fire("UPDATE_MOUSEOVER_UNIT")
eq(QT.members["n:Pygmy Surf Crawler"].tier, 2, "mouse moved off: lingering")

------------------------------------------------------------
-- Alongside the watch list
------------------------------------------------------------
-- Quest-only mobs reach the hooks: no watch-list entry needed (above). A unit
-- already on screen is matched after a rebuild, and a watched one doesn't alert
-- twice.
clean()
SlashCmdList.STAKEOUT("add Makrura Clacker")
plate("nameplate1", { name = "Makrura Clacker", guid = guid(3103), attackable = true })
plate("nameplate2", { name = "Ridgeshade Creeper", guid = guid(3112), attackable = true })
eq(#WoW.sounds, 1, "the watched one alerted once")
eq(shown(), "Makrura Clacker", "no quest yet: only the watch button")
WoW.questLog = { { questID = 5, title = "Two", rows = { row("monster", "0/5 Makrura Clacker slain"),
    row("monster", "0/6 Ridgeshade Creeper slain") } } }
WoW.fire("QUEST_ACCEPTED", 5)
WoW.fire("QUEST_LOG_UPDATE")
WoW.flushTimers()
eq(shown(), "Makrura Clacker,Ridgeshade Creeper", "the unit already on screen is matched after the rebuild")
eq(#WoW.sounds, 1, "...and the watched one didn't alert again")
local count = 0
for _, b in ipairs(T.buttons) do if b._shown and b.npcName == "Makrura Clacker" then count = count + 1 end end
eq(count, 1, "a name the watch list shows has one button, the watch list's")

-- A watch reset leaves quest state alone.
WoW.units.nameplate2 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
local before = QT.members["n:Ridgeshade Creeper"]
SlashCmdList.STAKEOUT("reset")
eq(QT.members["n:Ridgeshade Creeper"], before, "/stakeout reset keeps the quest members")
eq(before.tier, 2, "...and their sighting (still lingering)")
check(button("Ridgeshade Creeper"), "...and their button")

-- A watched name the watch list isn't showing still gets its quest button:
-- the watch list drops a name at once when its plate goes, the quest lingers.
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(T.detected["Makrura Clacker"], nil, "the watch list no longer shows it")
check(button("Makrura Clacker") and button("Makrura Clacker").tooltipLines,
    "...and the quest's own button takes over")
SlashCmdList.STAKEOUT("remove Makrura Clacker")

------------------------------------------------------------
-- Turned off: hooks are no-ops, no buttons
------------------------------------------------------------
clean()
WoW.questLog = { { questID = 1, title = "Crawlers", rows = { row("monster", "0/6 Pygmy Surf Crawler slain") } } }
Q.Rebuild()
SlashCmdList.STAKEOUT("quests off")
eq(StakeoutDB.questTargets, false, "/stakeout quests off")
plate("nameplate1", { name = "Pygmy Surf Crawler", guid = guid(3106), attackable = true })
eq(shown(), "", "off: no quest button")
eq(next(QT.members), nil, "...and nothing kept")
SlashCmdList.STAKEOUT("quests on")
WoW.flushTimers()
eq(shown(), "Pygmy Surf Crawler", "back on: the visible mob is matched again")

done("test_quests_detect")
