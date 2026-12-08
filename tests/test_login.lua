------------------------------------------------------------
-- test_login.lua - settings that load back, and no build tracking.
--
-- A session whose StakeoutDB arrives with svLoadCheck set really read the
-- file: no settings notice, the list is kept. No copy records or announces the
-- client build (#85): a new build is a diff, made centrally.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
local H = dofile("tests/harness.lua")

WoW.build = "70400"
WoW.version = "dev"
local T = WoW.loadAddon({ savedDB = { svLoadCheck = 3, npcList = { "Mother Fang" }, markerIndex = 8 } })

eq(T.settingsLoaded(), true, "svLoadCheck arrived: settings loaded")
eq(StakeoutDB.svLoadCheck, 4, "and it is counted on")
eq(StakeoutDB.npcList[1], "Mother Fang", "the saved list is kept")
eq(StakeoutDB.markerIndex, 8, "a saved setting is not overwritten by its default")
eq(StakeoutDB.soundChoice, "Raid Warning", "a missing setting gets its default")
check(not WoW.chatText():find("No saved settings for this character", 1, true), "no settings notice once they load")

------------------------------------------------------------
-- #85: no build note and no build saved, on any build, in a dev copy too.
------------------------------------------------------------
check(not WoW.chatText():find("Client build changed", 1, true), "no build note at login: " .. WoW.chatText())
eq(StakeoutDB.lastBuild, nil, "no build is saved")

-- A file from before #85 holds lastBuild: it's left as it is, and nothing
-- reads or writes it (the owner's decision on #85: no cleanup code).
WoW.reset()
WoW.build, WoW.version = "70500", "dev"
WoW.loadAddon({ savedDB = { svLoadCheck = 3, lastBuild = "70400" } })
check(WoW.chatText():find("Loaded.", 1, true), "logged in on a newer build")
check(not WoW.chatText():find("Client build changed", 1, true), "...with no build note from the old lastBuild")
eq(StakeoutDB.lastBuild, "70400", "...which is left untouched")

done("test_login")
