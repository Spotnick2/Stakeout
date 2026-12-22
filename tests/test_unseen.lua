------------------------------------------------------------
-- test_unseen.lua - buttons for watched NPCs not seen yet (#134): off by
-- default, one per watched name in any case, in place whether seen or not,
-- giving way to a quest's button, and refreshed by every change to the list.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

StakeoutDB = { svLoadCheck = 1, npcList = { "Jed Runewatcher" }, watchUnseen = true, layout = "list" }
local T, ns = WoW.loadAddon()
local slash = SlashCmdList.STAKEOUT

local function shown()
    local names = {}
    for _, b in ipairs(T.buttons) do if b._shown then names[#names + 1] = b.npcName end end
    return table.concat(names, ", ")
end
local function buttonOf(name)
    for _, b in ipairs(T.buttons) do if b._shown and b.npcName == name then return b end end
end

-- Saved on: there at login, before any sighting.
eq(shown(), "Jed Runewatcher", "a saved list has its buttons at login")
check(T.frame()._shown, "...and the frame shows")
local jed = buttonOf("Jed Runewatcher")
eq(jed:GetAttribute("macrotext"), "/cleartarget\n/targetexact Jed Runewatcher\n/tm [exists,nodead] !6", "left-click targets and marks")
eq(jed:GetAttribute("macrotext2"), "/cleartarget\n/targetexact Jed Runewatcher", "right-click only targets")
eq(jed.progress:GetText(), "not seen", "the row says not seen")
eq(next(T.announced), nil, "an unseen button alerts nothing")

-- The list: adding, removing, and the order.
slash("add zul'Lor; Captain Flat Tusk")
eq(shown(), "Captain Flat Tusk, Jed Runewatcher, zul'Lor", "added names get buttons, in order whatever their case")
slash("remove zul'Lor")
eq(shown(), "Captain Flat Tusk, Jed Runewatcher", "a removed one loses its button")

-- Seen: the same button in the same place, alerted; gone: not seen again.
jed = buttonOf("Jed Runewatcher")
local macro = jed:GetAttribute("macrotext")
WoW.SetUnit("target", { name = "Jed Runewatcher", guid = "Creature-0-1-0-1-10509-01" })
WoW.fire("PLAYER_TARGET_CHANGED")
check(T.announced["Jed Runewatcher"] == true, "targeting him alerts")
check(buttonOf("Jed Runewatcher") == jed, "his button keeps its place")
eq(jed:GetAttribute("macrotext"), macro, "...and its macro")
eq(jed.hunt, false, "...and no longer says not seen")
WoW.fire("UNIT_DIED", "Creature-0-1-0-1-10509-01")
check(buttonOf("Jed Runewatcher") == jed and jed.hunt, "dead: the button stays, not seen")
WoW.units = {}

-- One button for a name, whatever the capitals.
slash("clear")
eq(shown(), "", "a cleared list has no buttons")
check(not T.frame()._shown, "...and no frame")
slash("add diseased wolf")
eq(shown(), "diseased wolf", "unseen: as typed")
WoW.SetUnit("target", { name = "Diseased Wolf", guid = "Creature-0-1-0-1-1817-01" })
WoW.fire("PLAYER_TARGET_CHANGED")
eq(shown(), "Diseased Wolf", "seen: one button, the game's spelling")
WoW.units = {}
slash("clear")

-- A list from an older version: a repeat in another case, a line break.
StakeoutDB.npcList = { "Mother Fang", "mother fang", "Bad\nName" }
T.RefreshTargetFrame()
eq(shown(), "Mother Fang", "a repeat and a name no macro takes get no button")

-- A quest target that is watched keeps its watch slot, seen or not (Codex on
-- #135): the button never moves from under the cursor at the sighting.
StakeoutDB.npcList = { "Mother Fang", "Zul'Lor" }
local realQuests = ns.quests
ns.quests = { ButtonSpecs = function()
    return { { name = "Mother Fang", row = "enemy", macrotext = "/targetexact Mother Fang", progress = "0/1" } }
end }
T.RefreshTargetFrame()
eq(shown(), "Mother Fang, Zul'Lor", "one button with a quest's")
local fang = buttonOf("Mother Fang")
eq(fang.questButton, false, "...the watch list's")
check(ns.core.IsWatchDisplayed("mother fang"), "...and the quests are told, in any case")
local at = fang._points[#fang._points][5]
WoW.SetUnit("target", { name = "Mother Fang", guid = "Creature-0-1-0-1-471-01" })
WoW.fire("PLAYER_TARGET_CHANGED")
check(buttonOf("Mother Fang") == fang and fang._points[#fang._points][5] == at, "seen: the same button, the same place")
ns.quests = realQuests

-- Icons: a cached face is greyed while unseen, plain while seen; in combat too.
slash("layout icons")
check(fang.portrait and not fang.portrait._desaturated, "seen: a plain face")
WoW.units = {}
WoW.fire("UNIT_DIED", "Creature-0-1-0-1-471-01")
check(fang.portrait and fang.portrait._desaturated, "dead: the same face, greyed")
check(buttonOf("Zul'Lor").icon._desaturated, "never seen: the icon greyed")
WoW.combat = true
WoW.SetUnit("target", { name = "Mother Fang", guid = "Creature-0-1-0-1-471-02" })
WoW.fire("PLAYER_TARGET_CHANGED")
check(not fang.portrait._desaturated and not fang.hunt, "seen in combat: plain at once")
WoW.units = {}
WoW.fire("UNIT_DIED", "Creature-0-1-0-1-471-02")
check(fang.portrait._desaturated and fang.hunt, "dead in combat: greyed at once")
-- Turned off mid-fight: the buttons stay until it ends, and keep following.
slash("unseen off")
WoW.SetUnit("target", { name = "Mother Fang", guid = "Creature-0-1-0-1-471-03" })
WoW.fire("PLAYER_TARGET_CHANGED")
check(fang._shown and not fang.portrait._desaturated and not fang.hunt, "off pending: a sighting still shows")
WoW.units = {}
WoW.fire("UNIT_DIED", "Creature-0-1-0-1-471-03")
check(fang.portrait._desaturated and fang.hunt, "...and so does a death")
WoW.combat = false
T.OnCombatEnd()
eq(shown(), "", "...and they go when combat ends")
-- Turned on mid-fight: the buttons there keep the old look until it ends.
WoW.SetUnit("target", { name = "Mother Fang", guid = "Creature-0-1-0-1-471-04" })
WoW.fire("PLAYER_TARGET_CHANGED")
fang = buttonOf("Mother Fang")
WoW.combat = true
slash("unseen on")
WoW.units = {}
WoW.fire("UNIT_DIED", "Creature-0-1-0-1-471-04")
check(fang._shown and not fang.hunt, "on pending: a death marks nothing yet")
WoW.combat = false
T.OnCombatEnd()
eq(shown(), "Mother Fang, Zul'Lor", "...and every button is there when combat ends")
fang = buttonOf("Mother Fang")
check(fang.portrait and fang.portrait._desaturated, "...the unseen face greyed")
slash("layout list")
check(not fang.portrait._desaturated, "a row's face is never greyed")
eq(fang.progress:GetText(), "not seen", "...its text says it")
StakeoutDB.npcList = { "Mother Fang" }
T.RefreshTargetFrame()

-- In combat nothing changes until it ends.
WoW.combat = true
slash("unseen off")
check(WoW.chatText():find("when combat ends", 1, true), "in combat, it says the buttons wait")
check(T.frame()._shown, "...and they do")
WoW.combat = false
T.OnCombatEnd()
check(not T.frame()._shown, "off: gone when combat ends")
eq(StakeoutDB.watchUnseen, false, "off is saved")

-- The checkbox and the command are one switch.
T.CreateConfigFrame()
local cb = StakeoutConfigFrame.unseenCheck
eq(cb:GetChecked(), false, "the checkbox shows off")
slash("unseen on")
eq(cb:GetChecked(), true, "...follows the command")
eq(shown(), "Mother Fang", "...and the buttons are back")
cb:SetChecked(false)
cb:GetScript("OnClick")(cb)
eq(StakeoutDB.watchUnseen, false, "unticking it saves off")
eq(shown(), "", "...and drops the buttons")

done("test_unseen")
