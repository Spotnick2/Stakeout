------------------------------------------------------------
-- test_detection.lua - sightings, secret reads, deaths, expiry, combat.
--
--   & 'C:\Program Files (x86)\Lua\5.1\lua.exe' tests\test_detection.lua
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
local H = dofile("tests/harness.lua")

local T = WoW.loadAddon()
local detected, announced = T.detected, T.announced

local function clean()
    for k in pairs(detected) do detected[k] = nil end
    for k in pairs(announced) do announced[k] = nil end
    for k in pairs(T.quietGuids) do T.quietGuids[k] = nil end
    WoW.units, WoW.sounds, WoW.chat, WoW.flashes, WoW.combat = {}, {}, {}, 0, false
    T.RefreshTargetFrame()
end

SlashCmdList.STAKEOUT("add Rare Mob; Twin Mob")

------------------------------------------------------------
-- A watched NPC on a nameplate
------------------------------------------------------------
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check(detected["Rare Mob"] ~= nil, "a watched NPC on a plate is detected")
eq(#WoW.sounds, 1, "one alert sound")
eq(WoW.flashes, 1, "one taskbar flash")
check(WoW.chatText():find("Detected: Rare Mob", 1, true), "the chat names it")

local btn = T.buttons[1]
check(btn and btn._shown, "a target button is shown")
eq(btn:GetAttribute("type"), "macro", "left-click runs a macro")
eq(btn:GetAttribute("macrotext"), "/cleartarget\n/targetexact Rare Mob\n/tm [exists,nodead] !6",
    "left-click targets by exact name (a corpse only when no live one is in reach, #95) and marks: " ..
    "SetRaidTarget is forbidden to addon code, the click does it; ! keeps the mark on a second click; " ..
    "no live target (a corpse, or none), no /tm")
eq(btn:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Rare Mob",
    "right-click only targets")

-- Skip dead mobs (#95): the corpse is dropped, on both clicks; the mark's
-- guard stays. A switch in combat waits for the fight to end.
StakeoutDB.skipDead = true
T.RefreshTargetFrame()
eq(btn:GetAttribute("macrotext"), "/cleartarget\n/targetexact Rare Mob\n/cleartarget [dead]\n/tm [exists,nodead] !6",
    "Skip dead mobs: the left click drops a corpse, and still marks only a live one")
eq(btn:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Rare Mob\n/cleartarget [dead]",
    "...and the right click drops it too")
WoW.combat = true
WoW.fire("PLAYER_REGEN_DISABLED")
local writes = 0
local realSet = getmetatable(btn).__index.SetAttribute
btn.SetAttribute = function(self, k, v) writes = writes + 1 return realSet(self, k, v) end
StakeoutDB.skipDead = false
T.RefreshTargetFrame()
eq(writes, 0, "turned off in combat: no attribute written")
eq(btn:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Rare Mob\n/cleartarget [dead]", "...the old macro stays")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
btn.SetAttribute = nil
eq(btn:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Rare Mob", "...and is rewritten when combat ends")
-- The settings' checkbox: saves it and rewrites the buttons.
SlashCmdList.STAKEOUT("config")
local sd = StakeoutConfigFrame.skipDeadCheck
check(sd and not sd:GetChecked(), "the settings' Skip dead mobs box, off by default")
sd:SetChecked(true)
sd._scripts.OnClick(sd)
check(StakeoutDB.skipDead == true, "...ticking it saves it")
eq(btn:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Rare Mob\n/cleartarget [dead]", "...and rewrites the buttons")
sd._scripts.OnEnter(sd)
check(table.concat(GameTooltip._lines or {}, "|"):find("Skip corpses when no live mob is in reach.", 1, true),
    "...its tooltip says what it does")
sd._scripts.OnLeave(sd)
sd:SetChecked(false)
sd._scripts.OnClick(sd)
eq(btn:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Rare Mob", "...unticking it puts them back")
StakeoutConfigFrame:Hide()
eq(btn:GetAttribute("typerelease"), nil, "no typerelease: it would double-fire")
eq(btn._forClicks and btn._forClicks[1], "AnyUp", "both edges registered (the secure handler picks one)")
eq(btn._forClicks and btn._forClicks[2], "AnyDown", "both edges registered")
check(T.frame()._shown, "the target frame is shown")

-- Seen again: no second alert
WoW.SetUnit("nameplate2", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
eq(#WoW.sounds, 1, "no repeat alert for the same NPC")

------------------------------------------------------------
-- Not watched, dead, a player: not sightings
------------------------------------------------------------
clean()
WoW.SetUnit("nameplate1", { name = "Boar", guid = "Creature-9", plate = true })
WoW.SetUnit("nameplate2", { name = "Rare Mob", guid = "Creature-1", plate = true, dead = true })
WoW.SetUnit("nameplate3", { name = "Rare Mob", guid = "Player-1", plate = true, player = true })
for i = 1, 3 do WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
eq(next(detected), nil, "unwatched, dead and player units are not sightings")

------------------------------------------------------------
-- Secret and unreadable units never pass through
------------------------------------------------------------
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", secretName = true })
eq(T.ReadNPC("nameplate1"), nil, "a secret name reads as no name")
WoW.SetUnit("nameplate2", { name = "Rare Mob", guid = "Creature-1", throws = true })
eq(T.ReadNPC("nameplate2"), nil, "a read that throws is caught and reads as no name")
WoW.SetUnit("nameplate3", { name = "Rare Mob", guid = "Creature-1", secretGuid = true })
local n, g = T.ReadNPC("nameplate3")
eq(n, "Rare Mob", "a secret GUID still gives the (plain) name")
eq(g, nil, "a secret GUID is dropped, not passed on")
check(pcall(WoW.fire, "UNIT_DIED", WoW.SECRET), "UNIT_DIED with a secret GUID is ignored, not an error")

------------------------------------------------------------
-- Deaths by GUID: two NPCs with the same name
------------------------------------------------------------
clean()
WoW.SetUnit("nameplate1", { name = "Twin Mob", guid = "Creature-A", plate = true })
WoW.SetUnit("nameplate2", { name = "Twin Mob", guid = "Creature-B", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
WoW.fire("UNIT_DIED", "Creature-A")
check(detected["Twin Mob"] ~= nil, "one of two same-name NPCs died: the button stays")
WoW.fire("UNIT_DIED", "Creature-Z")
check(detected["Twin Mob"] ~= nil, "an unrelated death changes nothing")
WoW.fire("UNIT_DIED", "Creature-B")
eq(detected["Twin Mob"], nil, "both died: the button goes")
eq(announced["Twin Mob"], nil, "and a respawn alerts again")
check(not T.frame()._shown, "the empty target frame hides")

------------------------------------------------------------
-- Leaving plate range; target and mouseover sightings linger
------------------------------------------------------------
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(detected["Rare Mob"], nil, "its plate is gone and it isn't targeted: gone at once")
check(announced["Rare Mob"], "walking out of range doesn't re-arm the alert")

clean()
WoW.SetUnit("mouseover", { name = "Rare Mob", guid = "Creature-1" })
WoW.fire("UPDATE_MOUSEOVER_UNIT")
check(detected["Rare Mob"] ~= nil, "a mouseover sighting counts")
WoW.units.mouseover = nil
WoW.advance(T.LINGER - 1)
T.Sweep()
check(detected["Rare Mob"] ~= nil, "it lingers for LINGER seconds")
WoW.advance(2)
T.Sweep()
eq(detected["Rare Mob"], nil, "then expires")

clean()
WoW.SetUnit("target", { name = "Rare Mob", guid = "Creature-1" })
WoW.fire("PLAYER_TARGET_CHANGED")
WoW.advance(T.LINGER * 3)
T.Sweep()
check(detected["Rare Mob"] ~= nil, "still targeted: it stays however long")

-- Plate gone but still targeted
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.SetUnit("target", { name = "Rare Mob", guid = "Creature-1" })
WoW.fire("PLAYER_TARGET_CHANGED")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
check(detected["Rare Mob"] ~= nil, "plate gone but still the target: it stays")

-- The other order (PR #9 review, P1): targeted first, then its plate shows
-- and leaves. The later plate sighting must not make the target forgotten.
clean()
WoW.SetUnit("target", { name = "Rare Mob", guid = "Creature-1" })
WoW.fire("PLAYER_TARGET_CHANGED")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
check(detected["Rare Mob"] ~= nil, "targeted, then plate came and went: it stays while targeted")
WoW.units.target = nil
WoW.advance(T.LINGER + 1)
T.Sweep()
eq(detected["Rare Mob"], nil, "and goes once it is neither targeted nor recent")

-- Same-name NPCs without plates (PR #9 review, P2): target A, mouseover B.
clean()
WoW.SetUnit("target", { name = "Twin Mob", guid = "Creature-A" })
WoW.fire("PLAYER_TARGET_CHANGED")
WoW.SetUnit("mouseover", { name = "Twin Mob", guid = "Creature-B" })
WoW.fire("UPDATE_MOUSEOVER_UNIT")
WoW.units.target.dead = true
WoW.fire("UNIT_DIED", "Creature-A")
check(detected["Twin Mob"] ~= nil, "A died; B (seen on mouseover) keeps the button")
T.Sweep()
check(detected["Twin Mob"] ~= nil, "the mouseover still shows B: it stays")
WoW.units.mouseover.dead = true
WoW.fire("UNIT_DIED", "Creature-B")
eq(detected["Twin Mob"], nil, "both died: gone")

-- Same-name pair: A walks out of range (no death), B dies (PR #9 follow-up).
-- A's GUID keeps the entry until it expires; the alert must re-arm then.
clean()
WoW.SetUnit("nameplate1", { name = "Twin Mob", guid = "Creature-A", plate = true })
WoW.SetUnit("nameplate2", { name = "Twin Mob", guid = "Creature-B", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
WoW.units.nameplate2 = nil
WoW.fire("UNIT_DIED", "Creature-B")
WoW.advance(T.LINGER + 1)
T.Sweep()
eq(detected["Twin Mob"], nil, "the entry expires once nothing shows it")
eq(announced["Twin Mob"], nil, "and a death on the way out re-arms the alert")

------------------------------------------------------------
-- Combat: detect and alert, but never touch the protected frame
------------------------------------------------------------
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")      -- creates the secure button out of combat
clean()
WoW.combat = true
WoW.SetUnit("nameplate1", { name = "Twin Mob", guid = "Creature-A", plate = true })
local ok, err = pcall(WoW.fire, "NAME_PLATE_UNIT_ADDED", "nameplate1")
check(ok, "a sighting in combat doesn't touch the protected frame (" .. tostring(err) .. ")")
check(detected["Twin Mob"] ~= nil, "it is still recorded in combat")
eq(#WoW.sounds, 1, "and still alerts in combat")
ok, err = pcall(WoW.fire, "UNIT_DIED", "Creature-A")
check(ok, "a death in combat doesn't touch the protected frame (" .. tostring(err) .. ")")
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.combat = false
WoW.fire("PLAYER_REGEN_ENABLED")
eq(T.buttons[1]:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Twin Mob",
    "the buttons are rebuilt when combat ends")

------------------------------------------------------------
-- Marking off: no right-click action
------------------------------------------------------------
clean()
StakeoutDB.enableMarking = false
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
-- With type2 unset, the secure handler falls back to "type": right-click
-- targets like left-click, and never marks.
eq(T.buttons[1]:GetAttribute("type2"), nil, "marking off: right-click falls back to the targeting macro")
eq(T.buttons[1]:GetAttribute("macrotext2"), nil, "marking off: no mark macro")
StakeoutDB.enableMarking = true

------------------------------------------------------------
-- /code-review findings on PR #9
------------------------------------------------------------

-- 1. The plate goes before UNIT_DIED arrives: the death still re-arms.
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
eq(detected["Rare Mob"], nil, "plate removed first: the entry is gone")
WoW.fire("UNIT_DIED", "Creature-1")
eq(announced["Rare Mob"], nil, "a late UNIT_DIED still re-arms the alert")

-- 2 + 5. No matchable death (secret GUID, or killed out of range): the alert
-- re-arms REARM seconds after the detection ends, and not before.
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true, secretGuid = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
WoW.sounds = {}
WoW.advance((T.REARM or 60) - 5)
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
eq(#WoW.sounds, 0, "back within REARM (range-edge flicker): no second alert")
WoW.units.nameplate1 = nil
WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
WoW.advance((T.REARM or 60) + 1)
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
eq(#WoW.sounds, 1, "back after REARM (a respawn nobody saw die): it alerts again")

-- 7. A plate token that no longer shows the NPC (a missed REMOVED) is pruned.
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
WoW.SetUnit("nameplate1", { name = "Boar", guid = "Creature-9", plate = true })   -- token reused
T.Sweep()
eq(detected["Rare Mob"], nil, "a stale plate token can't keep a button forever")

-- 8. Reset and add rescan the target and mouseover too.
clean()
WoW.SetUnit("target", { name = "Rare Mob", guid = "Creature-1" })
SlashCmdList.STAKEOUT("reset")
check(detected["Rare Mob"] ~= nil, "reset keeps a targeted NPC that has no plate")
clean()
SlashCmdList.STAKEOUT("remove Rare Mob")
WoW.SetUnit("target", { name = "Rare Mob", guid = "Creature-1" })
SlashCmdList.STAKEOUT("add Rare Mob")
check(detected["Rare Mob"] ~= nil, "adding the current target's name detects it at once")

-- 10. A creature whose name arrives late (UNIT_NAME_UPDATE).
clean()
WoW.SetUnit("nameplate1", { name = "Unknown", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
eq(detected["Rare Mob"], nil, "not yet cached: no match")
WoW.units.nameplate1.name = "Rare Mob"
WoW.fire("UNIT_NAME_UPDATE", "nameplate1")
check(detected["Rare Mob"] ~= nil, "UNIT_NAME_UPDATE catches it")
check(pcall(WoW.fire, "UNIT_NAME_UPDATE", WoW.SECRET), "a secret unit token is ignored")

-- 11. A player's pet named like a rare is not a sighting.
clean()
WoW.SetUnit("mouseover", { name = "Rare Mob", guid = "Pet-1", controlled = true })
WoW.fire("UPDATE_MOUSEOVER_UNIT")
eq(detected["Rare Mob"], nil, "player-controlled units are not sightings")

-- 14. Seeing a detected NPC again doesn't rebuild the buttons.
clean()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-1", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
local rebuilt = 0
local realSetAttribute = T.buttons[1].SetAttribute
T.buttons[1].SetAttribute = function(...) rebuilt = rebuilt + 1 return realSetAttribute(...) end
WoW.SetUnit("mouseover", { name = "Rare Mob", guid = "Creature-1" })
WoW.fire("UPDATE_MOUSEOVER_UNIT")
eq(rebuilt, 0, "a repeat sighting leaves the buttons (and a hovered tooltip) alone")
T.buttons[1].SetAttribute = nil

-- 15. A name typed in another case still matches (#86).
clean()
SlashCmdList.STAKEOUT("add diseased wolf")
WoW.SetUnit("nameplate1", { name = "Diseased Wolf", guid = "Creature-7", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check(detected["Diseased Wolf"] ~= nil, "a list name in lower case finds the mob")
eq(detected["diseased wolf"], nil, "...keyed by the name as seen")
eq(#WoW.sounds, 1, "...with its alert")
check(WoW.chatText():find("Detected: Diseased Wolf", 1, true), "...naming it as the game does")
local wolf
for _, b in ipairs(T.buttons) do
    if b._shown and (b:GetAttribute("macrotext2") or b:GetAttribute("macrotext") or ""):find("Wolf", 1, true) then
        wolf = b
    end
end
check(wolf ~= nil, "...and it gets a button")
check(((wolf and wolf:GetAttribute("macrotext")) or ""):find("/targetexact Diseased Wolf", 1, true),
    "...whose macro uses the game's capitals")

-- Removing it in yet another case ends the detection seen under the game's.
SlashCmdList.STAKEOUT("remove DISEASED WOLF")
eq(detected["Diseased Wolf"], nil, "removing the name in any case forgets its detection")
eq(announced["Diseased Wolf"], nil, "...and its alert state")
eq(T.quietGuids["Diseased Wolf"], nil, "...and the GUIDs it saw, so a late death can't re-arm a later watch")
check(WoW.chatText():find("Removed:|r diseased wolf", 1, true), "...naming the entry as it was written")
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
eq(detected["Diseased Wolf"], nil, "...and the mob is no longer watched")

-- C_Intl.ToLower folds accented capitals, which string.lower can't; a
-- C_Intl that throws falls back to string.lower.
clean()
local realIntl = C_Intl
C_Intl = { ToLower = function(s) return (s:gsub("\195\137", "\195\169"):lower()) end }   -- É -> é
SlashCmdList.STAKEOUT("add \195\169lite gardien")
WoW.SetUnit("nameplate1", { name = "\195\137lite Gardien", guid = "Creature-8", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check(detected["\195\137lite Gardien"] ~= nil, "C_Intl.ToLower matches an accented capital")
SlashCmdList.STAKEOUT("remove \195\169lite gardien")
clean()
C_Intl = { ToLower = function() error("broken on purpose") end }
SlashCmdList.STAKEOUT("add rare beast")
WoW.SetUnit("nameplate1", { name = "Rare Beast", guid = "Creature-9", plate = true })
WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check(detected["Rare Beast"] ~= nil, "a C_Intl.ToLower that throws falls back to string.lower")
SlashCmdList.STAKEOUT("remove rare beast")
C_Intl = realIntl

------------------------------------------------------------
-- 16. A late death re-arms only its own detection's quiet (#113).
------------------------------------------------------------
local function plateIn(guid)
    WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = guid, plate = true })
    WoW.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
end
local function plateOut()
    WoW.units.nameplate1 = nil
    WoW.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
end
local function quietRuns() return type(announced["Rare Mob"]) == "number" end

-- Spawn A comes and goes; its quiet runs out; spawn B comes and goes.
clean()
plateIn("Creature-A")
plateOut()
check(quietRuns(), "A left: quiet")
WoW.advance(T.REARM + 1)
plateIn("Creature-B")
eq(#WoW.sounds, 2, "B, after A's quiet: alerts")
plateOut()
check(quietRuns(), "B left: quiet")
WoW.fire("UNIT_DIED", "Creature-A")
check(quietRuns(), "#113: A's late death leaves B's quiet intact")
plateIn("Creature-B")
eq(#WoW.sounds, 2, "...so walking back to B doesn't alert a second time")
-- A matching death just after the plate goes still re-arms at once.
plateOut()
WoW.fire("UNIT_DIED", "Creature-B")
eq(announced["Rare Mob"], nil, "B's own death, just after its plate went: re-armed at once")
plateIn("Creature-C")
eq(#WoW.sounds, 3, "and its respawn alerts")

-- The same with the sweep between them: the expired quiet's GUIDs are
-- dropped once they can't affect an alert.
clean()
plateIn("Creature-A")
plateOut()
eq(T.quietGuids["Rare Mob"] and T.quietGuids["Rare Mob"]["Creature-A"], true, "A's GUID is kept while its quiet runs")
T.Sweep()
check(T.quietGuids["Rare Mob"] ~= nil, "...through a sweep inside the quiet")
WoW.advance(T.REARM + 1)
T.Sweep()
eq(T.quietGuids["Rare Mob"], nil, "a sweep after the quiet drops it")
plateIn("Creature-B")
plateOut()
WoW.fire("UNIT_DIED", "Creature-A")
check(quietRuns(), "and A's death then can't touch B's quiet")

-- Clear and reset drop the identities with the detections, and a re-added
-- name starts clean.
clean()
plateIn("Creature-A")
plateOut()
check(next(T.quietGuids) ~= nil, "a quiet with its GUIDs")
SlashCmdList.STAKEOUT("reset")
eq(next(T.quietGuids), nil, "#113: reset drops them")
plateIn("Creature-A")
plateOut()
SlashCmdList.STAKEOUT("remove rare mob")
eq(T.quietGuids["Rare Mob"], nil, "removing the name drops them (in any capitals)")
SlashCmdList.STAKEOUT("add Rare Mob")
plateIn("Creature-A")
plateOut()
SlashCmdList.STAKEOUT("clear")
eq(next(T.quietGuids), nil, "clear drops them")
SlashCmdList.STAKEOUT("add Rare Mob; Twin Mob")
WoW.sounds = {}
plateIn("Creature-B")
eq(#WoW.sounds, 1, "re-added: B alerts")
plateOut()
WoW.fire("UNIT_DIED", "Creature-A")
check(quietRuns(), "and a death from before the clear leaves B's quiet intact")

------------------------------------------------------------
-- 17. A watched plate reused by another spawn of the name (#114).
------------------------------------------------------------
clean()
plateIn("Creature-A")
eq(#WoW.sounds, 1, "A on the plate: one alert")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true })   -- no event
T.Sweep()
eq(detected["Rare Mob"].plates.nameplate1, "Creature-B", "#114: the sweep moves the plate to B")
WoW.fire("UNIT_DIED", "Creature-A")
check(detected["Rare Mob"] ~= nil, "A's late death keeps the detection")
check(T.buttons[1]._shown, "...and B's button")
eq(#WoW.sounds, 1, "...with no second arrival alert")
T.Sweep()
check(detected["Rare Mob"] ~= nil, "the next sweep keeps it too")
WoW.fire("UNIT_DIED", "Creature-B")
eq(detected["Rare Mob"], nil, "B's own death clears it")

-- The GUID is unreadable during the switch: the plate isn't A's any more.
clean()
plateIn("Creature-A")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true, secretGuid = true })
T.Sweep()
eq(detected["Rare Mob"].plates.nameplate1, true, "an unreadable GUID: the plate holds an unknown spawn")
WoW.fire("UNIT_DIED", "Creature-A")
check(detected["Rare Mob"] ~= nil and T.buttons[1]._shown, "A's late death keeps the button")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true })
T.Sweep()
eq(detected["Rare Mob"].plates.nameplate1, "Creature-B", "readable again: the plate holds B")
WoW.fire("UNIT_DIED", "Creature-B")
eq(detected["Rare Mob"], nil, "and B's death clears it")
eq(#WoW.sounds, 1, "one alert all along")

-- Codex on #127, 1: A's death arrives before any sweep saw the switch.
clean()
plateIn("Creature-A")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true })   -- no event, no sweep
WoW.fire("UNIT_DIED", "Creature-A")
check(detected["Rare Mob"] ~= nil and T.buttons[1]._shown, "death before the sweep: B's button stays")
eq(detected["Rare Mob"].plates.nameplate1, "Creature-B", "the plate follows B")
eq(#WoW.sounds, 1, "no second alert")
WoW.fire("UNIT_DIED", "Creature-B")
eq(detected["Rare Mob"], nil, "B's death clears it")
-- ...with B's GUID unreadable.
clean()
plateIn("Creature-A")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true, secretGuid = true })
WoW.fire("UNIT_DIED", "Creature-A")
check(detected["Rare Mob"] ~= nil and T.buttons[1]._shown, "unreadable B, death before the sweep: the button stays")
eq(detected["Rare Mob"].plates.nameplate1, true, "the plate holds an unknown spawn")
-- The plate still shows the dying A (dead by now): it goes, as before.
clean()
plateIn("Creature-A")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-A", plate = true, dead = true })
WoW.fire("UNIT_DIED", "Creature-A")
eq(detected["Rare Mob"], nil, "the plate of the one that died goes with it")

-- Codex on #127, 2: B dies first, A's death never arrives.
clean()
plateIn("Creature-A")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true })
T.Sweep()
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true, dead = true })
WoW.fire("UNIT_DIED", "Creature-B")
eq(detected["Rare Mob"], nil, "B's death took the last plate: it ends now, not after LINGER")
check(not T.buttons[1]._shown, "and the button goes")
eq(announced["Rare Mob"], nil, "a death re-arms the alert")
-- ...but a live one of the name still in the target keeps it.
clean()
plateIn("Creature-A")
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true })
T.Sweep()
WoW.SetUnit("target", { name = "Rare Mob", guid = "Creature-C" })
WoW.SetUnit("nameplate1", { name = "Rare Mob", guid = "Creature-B", plate = true, dead = true })
WoW.fire("UNIT_DIED", "Creature-B")
check(detected["Rare Mob"] ~= nil and T.buttons[1]._shown, "another live one targeted: the button stays")

done("test_detection")
