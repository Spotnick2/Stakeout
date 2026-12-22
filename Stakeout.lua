-------------------------------------------------------------------------------
-- Stakeout — watch a list of NPCs and target them with one click
-- WoW: Forever 1.60.1 (Interface 16001). What this client allows is measured
-- in docs/FOREVER-PROBE.md; read AGENTS.md before changing detection or the
-- secure buttons.
-------------------------------------------------------------------------------
local addonName, ns = ...
ns = ns or {}
-- Theme.lua loads first: the windows' look (WoW Forever, or glass).
local Theme = ns.theme

Stakeout = Stakeout or {}
local Stakeout = Stakeout

-- Cached API
local fmt              = string.format
local tinsert, tremove = table.insert, table.remove
local GetTime          = GetTime
local InCombatLockdown = InCombatLockdown
local UnitExists       = UnitExists
local UnitName         = UnitName
local UnitGUID         = UnitGUID
local UnitIsDead       = UnitIsDead
local UnitIsPlayer     = UnitIsPlayer
local GetNamePlates    = C_NamePlate.GetNamePlates
local FlashClientIcon  = FlashClientIcon
local PlaySound        = PlaySound
local PlaySoundFile    = PlaySoundFile
local wipe             = wipe
local CreateFrame      = CreateFrame
local issecretvalue    = issecretvalue

-------------------------------------------------------------------------------
-- Settings
--
-- SavedVariables load back since build 70009 (PORTING-TBC-TO-FOREVER.md; on
-- earlier builds they were written but never read). A setting missing from the
-- file starts from these defaults. Every write to StakeoutDB goes through the
-- functions in the owner region below, so a migration lands in one place.
-- tests/test_settings fails on a write anywhere else.
-------------------------------------------------------------------------------
local defaults = {
    npcList          = {},      -- { "Mob Name One", "Mob Name Two", ... }
    enableMarking    = true,    -- left-click a button: target and raid-mark (right-click: target only)
    markerIndex      = 6,       -- blue square (1=star, 2=circle, ... 8=skull)
    buttonIcon       = 1,       -- target frame button icon (see BUTTON_ICONS)
    flashOnFind      = true,    -- flash taskbar icon on detection
    soundOnFind      = true,    -- play sound on first detection
    soundChoice      = "Raid Warning",  -- alert sound name (see GetAlertSounds)
    watchUnseen      = false,   -- a button for every watched name, seen or not, to click for a rare (#134)
    frameScale       = 1.0,
    lockFrame        = false,
    skipDead         = false,   -- mob buttons drop a corpse (/cleartarget [dead]); off: a corpse is targeted, unmarked (#95)
    -- What the buttons show (#98, Customize): each default is the look before it.
    showPortraits    = true,    -- the NPC's portrait once seen; off: always the icon
    showNames        = true,    -- the lists: the name
    showProgress     = true,    -- the lists: "3/10", "turn in", "not seen"
    showLabels       = true,    -- icons: the short name under a quest button
    showDistance     = false,   -- the distance on the button while the NPC is in sight
    tipDistance      = true,    -- the tooltip's "Distance:" line
    tipProgress      = true,    -- the tooltip's quest lines
    tipClicks        = true,    -- the tooltip's click hints
    layout           = "icons",   -- the target frame: "icons", "list" or "list2" (two columns; #88)
    theme            = "forever",  -- the windows' look, "forever" or "glass" (Theme.lua; after a /reload)
    followGlassUI    = true,    -- with Glass UI loaded, wear its look (Theme.lua; after a /reload)
    questTargets     = false,   -- experimental: buttons for what the quest log wants (Quests.lua)
    questOther       = false,   -- ...and for other units the client relates to a quest
    questHunt        = false,   -- ...and for quest mobs not seen yet, with a spawn within reach (#81)
    questMutes       = {},      -- [muteKey] = true; see SetQuestMute
}

-- Whether this session's settings came back from disk. svLoadCheck is written
-- every session and never defaulted, so it is only present at load when the
-- client really read the file. Its absence can't say why (a new character, or
-- a file that didn't load: #118).
local settingsLoaded = false

-- config-owner: begin
StakeoutDB = StakeoutDB or {}

local function EnsureDefaults()
    settingsLoaded = StakeoutDB.svLoadCheck ~= nil
    StakeoutDB.svLoadCheck = (tonumber(StakeoutDB.svLoadCheck) or 0) + 1
    -- The "raise the nameplate range" option is gone: plates stop at about
    -- 40 yd on this client whatever it was set to (FOREVER-PROBE.md §7).
    StakeoutDB.maxNameplateDist = nil
    for k, v in pairs(defaults) do
        if StakeoutDB[k] == nil then
            -- Tables are copied: the default must not be the live list.
            if type(v) == "table" then
                local copy = {}
                for i, item in ipairs(v) do copy[i] = item end
                v = copy
            end
            StakeoutDB[k] = v
        end
    end
end

local function SetConfig(key, value)
    StakeoutDB[key] = value
end

-- A watched name matches whatever its case (#86): "diseased wolf" finds a
-- Diseased Wolf. C_Intl.ToLower folds accented capitals too; string.lower
-- only folds A-Z. Only plain strings come here:
-- the list's own, and names ReadNPC has already checked aren't secret.
local function Fold(s)
    local toLower = C_Intl and C_Intl.ToLower
    if toLower then
        local ok, folded = pcall(toLower, s)
        if ok and type(folded) == "string" then return folded end
    end
    return s:lower()
end

-- Returns true if the name was added, false if it was already listed (in
-- any case).
local function AddNPC(name)
    local key = Fold(name)
    for _, npc in ipairs(StakeoutDB.npcList) do
        if Fold(npc) == key then return false end
    end
    tinsert(StakeoutDB.npcList, name)
    return true
end

-- Removes every entry with this name in any case (a list saved before #86
-- can hold two). Returns the first one removed, as it was written, or nil.
local function RemoveNPC(name)
    local key, removed = Fold(name), nil
    for i = #StakeoutDB.npcList, 1, -1 do
        local npc = StakeoutDB.npcList[i]
        if Fold(npc) == key then
            tremove(StakeoutDB.npcList, i)
            removed = npc
        end
    end
    return removed
end

local function ClearNPCs()
    wipe(StakeoutDB.npcList)
end

-- Quest target mutes (Quests.lua). "q<questID>" mutes a whole quest, and
-- "q<questID>:<objKey>:<npcId|name>" one target of one of its objectives.
-- Returns false for a key of neither shape.
local function SetQuestMute(key, on)
    if type(key) ~= "string" or not key:find("^q%d+$") and not key:find("^q%d+:.+:.+$") then return false end
    if type(StakeoutDB.questMutes) ~= "table" then StakeoutDB.questMutes = {} end
    StakeoutDB.questMutes[key] = on and true or nil
    return true
end

-- Forget the mutes of quests that left the log; activeIDs is [questID] = true.
-- Quests.lua calls this only after a read of an initialized log, so a log that
-- isn't loaded yet never wipes them. Returns how many went.
local function PruneQuestMutes(activeIDs)
    local mutes = StakeoutDB.questMutes
    if type(mutes) ~= "table" or type(activeIDs) ~= "table" then return 0 end
    local dropped = 0
    for key in pairs(mutes) do
        local id = type(key) == "string" and tonumber(key:match("^q(%d+)")) or nil
        if not (id and activeIDs[id]) then
            mutes[key] = nil
            dropped = dropped + 1
        end
    end
    return dropped
end
-- config-owner: end

-- The saved look; anything unknown is the default.
local function StoredLook()
    return Theme.IsLook(StakeoutDB.theme) and StakeoutDB.theme or "forever"
end

-------------------------------------------------------------------------------
-- Alert sounds
--
-- Numeric = SoundKit ID or FileDataID. Some entries only play through
-- PlaySoundFile (measured: they are FileDataIDs), so SafePlaySound tries both.
-- Built-in game-file PATHS are refused by this client and are not offered;
-- paths into DBM-Core's folder still play.
-------------------------------------------------------------------------------
local MEDIA = "Interface\\AddOns\\Stakeout\\Media\\"
local ALERT_SOUNDS_BASE = {
    { name = "Raid Warning",          id = 8959  },
    { name = "Ready Check",           id = 8960  },
    { name = "Whisper",               id = 3081  },
    { name = "Murloc Aggro",          id = 416   },
    { name = "Alarm Clock",           id = 12889 },
    { name = "Loatheb: I See You",    id = 8826  },
    { name = "Horn of Awakening",     id = 7034  },
    { name = "Horn of Cenarius",      id = 10843 },
    { name = "Horn: Dwarf",           id = 10966 },
    { name = "Foghorn",               id = 11630 },
    { name = "Boat Warning",          id = 10170 },
    { name = "PvP Warning: Alliance", id = 8455  },
    { name = "PvP Warning: Horde",    id = 8456  },
    { name = "PvP: Flag Taken",       id = 8457  },
    { name = "PvP: Enter Queue",      id = 8458  },
    { name = "PvP: Through Queue",    id = 8459  },
    { name = "Bell: Dwarf/Gnome",     id = 7234  },
    -- NodeRadar's sounds (the owner, #94's PR): Blizzard's minimap ping, two
    -- of the client's own files by FileDataID, and six from Pixabay that ship
    -- in Media/ (LICENSE, "Third-party sounds"). NodeRadar heard each one on
    -- 70450. `file` plays through PlaySoundFile only, so a FileDataID is never
    -- tried as a SoundKit ID.
    { name = "Minimap Ping",          id = 3175 },
    { name = "Sonar Ping",            file = 569006 },
    { name = "Radar Ping",            file = 7466154 },
    { name = "Sonar",                 file = MEDIA .. "Sonar.ogg" },
    { name = "Radar Blip",            file = MEDIA .. "RadarBlip.ogg" },
    { name = "Deep Sea Sonar",        file = MEDIA .. "DeepSea.ogg" },
    { name = "Bell Chime",            file = MEDIA .. "BellChime.ogg" },
    { name = "Notification",          file = MEDIA .. "Notification.ogg" },
    { name = "HUD Ping",              file = MEDIA .. "HudPing.ogg" },
}
-- Requires DBM-Core; string paths always use PlaySoundFile()
local ALERT_SOUNDS_DBM_CORE = {
    { name = "Algalon: Beware!",        id = "Interface\\AddOns\\DBM-Core\\sounds\\ClassicSupport\\UR_Algalon_BHole01.ogg" },
    { name = "BB Wolf: Run Away",       id = "Interface\\AddOns\\DBM-Core\\sounds\\ClassicSupport\\HoodWolfTransformPlayer01.ogg" },
    { name = "Illidan: Not Prepared",   id = "Interface\\AddOns\\DBM-Core\\sounds\\ClassicSupport\\BLACK_Illidan_04.ogg" },
    { name = "Illidan: Not Prepared2",  id = "Interface\\AddOns\\DBM-Core\\sounds\\ClassicSupport\\VO_703_Illidan_Stormrage_03.ogg" },
    { name = "Kil'Jaeden: Destruction", id = "Interface\\AddOns\\DBM-Core\\sounds\\ClassicSupport\\KILJAEDEN02.ogg" },
    { name = "Air Horn",                id = "Interface\\AddOns\\DBM-Core\\sounds\\AirHorn.ogg" },
    { name = "Alarm Clock (DBM)",       id = "Interface\\AddOns\\DBM-Core\\sounds\\alarmclockbeeps.ogg" },
}

local function GetAlertSounds()
    local list = {}
    for _, v in ipairs(ALERT_SOUNDS_BASE) do tinsert(list, v) end
    if C_AddOns.IsAddOnLoaded("DBM-Core") then
        for _, v in ipairs(ALERT_SOUNDS_DBM_CORE) do tinsert(list, v) end
    end
    return list
end

-- Both PlaySound and PlaySoundFile return `willPlay` first; nil means the
-- engine refused. The caller falls back to Raid Warning.
local function SafePlaySound(entry)
    if not entry then return false end
    if entry.file ~= nil then return PlaySoundFile(entry.file, "Master") and true or false end
    local id = entry.id
    if type(id) == "string" then
        return PlaySoundFile(id, "Master") and true or false
    elseif type(id) == "number" then
        if PlaySound(id, "Master") then return true end
        return PlaySoundFile(id, "Master") and true or false
    end
    return false
end

local function PlayAlertSound()
    local choice = StakeoutDB.soundChoice or "Raid Warning"
    local entry
    for _, s in ipairs(GetAlertSounds()) do
        if s.name == choice then entry = s; break end
    end
    entry = entry or ALERT_SOUNDS_BASE[1]
    if not SafePlaySound(entry) and entry ~= ALERT_SOUNDS_BASE[1] then
        SafePlaySound(ALERT_SOUNDS_BASE[1])
    end
end

-- Button icon choices for the target frame
local BUTTON_ICONS = {
    { name = "Sword",         texture = 135274 },                                              -- INV_Sword_04
    { name = "Blue Square",   texture = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_6" },
    { name = "Skull",         texture = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8" },
    { name = "Star",          texture = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1" },
    { name = "Moon",          texture = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_5" },
    { name = "Crosshair",     texture = "Interface\\Minimap\\Tracking\\None" },
    { name = "Exclamation",   texture = "Interface\\GossipFrame\\AvailableQuestIcon" },
    { name = "Eye",           texture = "Interface\\Icons\\Ability_EyeOfTheOwl" },
}

local function GetButtonIcon()
    local entry = BUTTON_ICONS[StakeoutDB.buttonIcon or 1]
    return entry and entry.texture or BUTTON_ICONS[1].texture
end

-------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------
local function Print(msg, ...)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ccff[Stakeout]|r " .. fmt(msg, ...))
end

-- name: a plain string from ReadNPC. The detection is keyed by this observed
-- name, not the list's spelling, so the button's /targetexact gets the
-- game's own capitals.
local function IsInNPCList(name)
    local key = Fold(name)
    for _, npc in ipairs(StakeoutDB.npcList) do
        if npc == name or Fold(npc) == key then return true end
    end
    return false
end

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

-- Longer than any NPC name, and short enough that one name always fits a
-- macro line, the "#stakeout" marker line included.
local NAME_MAX = 100

-- A name that can go into a /targetexact line as it is: a plain string, no
-- control character (a newline would start a second macro command), and no
-- longer than NAME_MAX. Names that come from other addons' data pass this
-- before they reach a button.
local function MacroSafeName(name)
    return type(name) == "string" and not IsSecret(name) and name ~= ""
        and #name <= NAME_MAX and not name:find("%c")
end

-- Name and GUID of a live NPC unit, or nil when the unit is absent, dead, a
-- player, or unreadable. Unit identity can be secret on this client, and a
-- secret throws when it is compared or truth-tested, not only when read - so
-- every touch happens inside the pcall. An unreadable unit is never treated
-- as "not on the list"; it simply isn't a sighting.
local function ReadNPCUnsafe(unit)
    if not UnitExists(unit) then return nil end
    local n = UnitName(unit)
    if IsSecret(n) or n == nil then return nil end
    -- Players, and anything a player controls (a pet named like a rare).
    if UnitIsPlayer(unit) or UnitPlayerControlled(unit) or UnitIsDead(unit) then return nil end
    local g = UnitGUID(unit)
    if IsSecret(g) then g = nil end
    return n, g
end

local function ReadNPC(unit)
    local ok, name, guid = pcall(ReadNPCUnsafe, unit)
    if ok then return name, guid end
    return nil
end

-- RegisterEvent throws on an unknown event and returns false when it refuses
-- one (registering the combat log is refused on this client). Both are
-- reported, so a missing handler is never silent.
local eventFailures = {}
local function RegisterEvents(frame, ...)
    for i = 1, select("#", ...) do
        local event = select(i, ...)
        local ok, registered = pcall(frame.RegisterEvent, frame, event)
        if not ok or registered == false then
            eventFailures[#eventFailures + 1] = event
            Print("|cffff6666Could not listen for %s on this client.|r Please report it.", event)
        end
    end
end

-------------------------------------------------------------------------------
-- Target Frame (the clickable UI)
--
-- The frame parents secure buttons, which makes it protected: in combat it
-- cannot be shown, hidden, moved or re-anchored, and its buttons' attributes
-- cannot change. Everything here defers to PLAYER_REGEN_ENABLED.
-------------------------------------------------------------------------------
local targetFrame
local targetButtons = {}
local detected  = {}   -- [name] = { plates = {[token]=guid|true}, guids = {[guid]=true}, unitId, lastSeen }
local announced = {}   -- [name] = true; one alert per name until it dies or is reset

-- The offsets are in the frame's own units, so the scale they were taken at
-- is saved with them (#88: FitScale can lower it).
local function SaveFramePosition(frame)
    local point, _, relPoint, x, y = frame:GetPoint()
    SetConfig("framePos", { point, relPoint, x, y, frame:GetScale() })
end

-- How a button looks (#98): the layout constants and the drawing shared by
-- the target frame's secure buttons and Customize.lua's preview, which draws
-- plain buttons through the same functions. One table: this file's main
-- chunk was at Lua 5.1's 200-local limit then (#99). There is some room
-- again; Tools/local-headroom.lua measures it (AGENTS.md, #123).
local L = {}
ns.looks = L

local BUTTON_SIZE     = 26
local BUTTON_PAD      = 2
local HEADER_HEIGHT   = 16
L.BUTTONS_PER_ROW = 5
L.LABEL_HEIGHT    = 9    -- the name under a quest button (groups 2 and 3)

-- The list layouts (#88): the same secure buttons, made into rows. A row is
-- ROW_H tall, its face on the left, the whole name, the quest progress on the
-- right. Every row is as wide as the widest name needs, within ROW_W_MIN and
-- ROW_W_MAX (past that a name ends in "...").
local LAYOUTS       = { "icons", "list", "list2" }
local LAYOUT_LABELS = { icons = "Icons", list = "List", list2 = "List, two columns" }
local ROW_H         = 22
local ROW_GAP       = 2
local ROW_W_MIN     = 190
local ROW_W_MAX     = 320
L.ROW_PAD       = 6      -- the frame's margin left and right of the rows
L.GROUP_HEAD_H  = 12     -- "Watch list", "NPCs", "Quest mobs" above each group
L.GROUP_NAMES   = { "Watch list", "NPCs", "Quest mobs" }
-- What a row's right side can say besides a count (UpdateButtonLooks).
L.STATUS_WORDS  = { "not seen", "turn in", "talk" }
-- A face not drawn yet: a shadowed generic one, as the Armory does.
L.PLACEHOLDER      = "Interface\\Garrison\\Portraits\\FollowerPortrait_NoPortrait"
L.PLACEHOLDER_OLD  = "Interface\\CharacterFrame\\TempPortrait"
-- #94: an armed quest alert's mark (a gold dot when this doesn't load).
L.BELL             = "Interface\\Common\\VoiceChat-Speaker"
L.BELL_SIZE        = 12
L.DIST_SAMPLE      = "40+ yd"   -- the widest distance a row shows (#98)
L.BUTTON_SIZE, L.BUTTON_PAD, L.HEADER_HEIGHT = BUTTON_SIZE, BUTTON_PAD, HEADER_HEIGHT
L.LAYOUTS, L.LAYOUT_LABELS = LAYOUTS, LAYOUT_LABELS
L.ROW_H, L.ROW_GAP, L.ROW_W_MIN, L.ROW_W_MAX = ROW_H, ROW_GAP, ROW_W_MIN, ROW_W_MAX

-- What the buttons show (#98): each part's setting. Placement reads the
-- flags applied to the live frame (L.applied, set by RenderTargetFrame out of
-- combat), never the saved ones, so a change in combat waits whole.
function L.Flags()
    return {
        portraits = StakeoutDB.showPortraits ~= false, names = StakeoutDB.showNames ~= false,
        progress = StakeoutDB.showProgress ~= false, labels = StakeoutDB.showLabels ~= false,
        distance = StakeoutDB.showDistance == true,
    }
end
function L.Key(f)
    return table.concat({ f.portraits and 1 or 0, f.names and 1 or 0, f.progress and 1 or 0, f.labels and 1 or 0,
                          f.distance and 1 or 0 }, "")
end
-- The flags on the live frame: the applied ones, or the saved ones until the
-- first render applies them.
function L.Live() return L.applied or L.Flags() end

local function CurrentLayout()
    local l = StakeoutDB.layout
    return LAYOUT_LABELS[l] and l or "icons"
end

-- The player's scale, made smaller only when the frame wouldn't fit on the
-- screen at it (a long list at 300%, Codex on #88): every button stays in
-- reach. Out of combat only, the frame is protected; OnCombatEnd calls it.
local function FitScale()
    if not targetFrame or InCombatLockdown() or targetFrame.isMoving then return end
    local scale = StakeoutDB.frameScale or 1.0
    local w, h = targetFrame:GetWidth(), targetFrame:GetHeight()
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    if type(w) == "number" and type(h) == "number" and w > 0 and h > 0
        and type(sw) == "number" and type(sh) == "number" and sw > 0 and sh > 0 then
        scale = math.min(scale, sw / w, sh / h)
    end
    local old = targetFrame:GetScale()
    if type(old) == "number" and math.abs(old - scale) < 0.0001 then return end
    -- Where it is on the screen stays: the anchor's offsets are in the
    -- frame's units, so they change by old / new (as Blizzard's Edit Mode does).
    local point, rel, relPoint, x, y = targetFrame:GetPoint()
    targetFrame:SetScale(scale)
    if point and type(old) == "number" and type(x) == "number" and type(y) == "number" then
        targetFrame:ClearAllPoints()
        targetFrame:SetPoint(point, rel, relPoint, x * old / scale, y * old / scale)
    end
end

local function CreateTargetFrame()
    if targetFrame then return end

    targetFrame = CreateFrame("Frame", "StakeoutFrame", UIParent, "BackdropTemplate")

    local f = targetFrame
    f:SetSize(120, 30)
    f:SetScale(StakeoutDB.frameScale or 1.0)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:Hide()

    -- Built now, before the frame has any secure button: the glass is never
    -- touched again, and follows the frame's size through its anchors.
    if not Theme.Window(f, { small = true, header = HEADER_HEIGHT }) then
        f:SetBackdrop({
            bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 12,
            insets = { left = 2, right = 2, top = 2, bottom = 2 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.08, 0.85)
        f:SetBackdropBorderColor(0.3, 0.3, 0.3, 0.9)
    end

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.title:SetPoint("TOP", f, "TOP", 0, -4)
    f.title:SetText("|cff33ccffStakeout|r")

    -- Dragging. Moving a protected frame is refused in combat, so a drag
    -- never starts there, and one that combat interrupts is finished (and
    -- saved) when combat ends.
    f:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" or InCombatLockdown() then return end
        if StakeoutDB.lockFrame and not IsAltKeyDown() then return end
        self:StartMoving()
        self.isMoving = true
    end)
    f:SetScript("OnMouseUp", function(self)
        if not self.isMoving then return end
        if InCombatLockdown() then
            self.stopPending = true
            return
        end
        self.isMoving = nil
        self:StopMovingOrSizing()
        SaveFramePosition(self)
        FitScale()   -- the list may have grown during the drag
    end)

    if StakeoutDB.framePos then
        local p = StakeoutDB.framePos
        -- At the scale its offsets were saved at (before #88: the player's).
        local saved = tonumber(p[5])
        if saved and saved > 0 then f:SetScale(saved) end
        f:ClearAllPoints()
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    end

    FitScale()
end

-- A token showing the button's NPC now (#98, Codex on its plan): btn.unit is
-- only where it was seen at the last render. A watched one: its plates, the
-- target, the mouseover, its last token; a quest one: any token a member of
-- that name holds (Quests.lua). Each is checked with ReadNPC, secret-safe.
function L.TokenOf(name, quest)
    if type(name) ~= "string" then return nil end
    if quest then
        local q = ns.quests
        return q and type(q.TokenFor) == "function" and q.TokenFor(name) or nil
    end
    local entry = detected[name]
    if entry then
        for token in pairs(entry.plates) do
            if ReadNPC(token) == name then return token end
        end
    end
    for _, token in ipairs({ "target", "mouseover", entry and entry.unitId }) do
        if ReadNPC(token) == name then return token end
    end
end

-- How far the button's NPC is (Range.lua), while a token shows it: the long
-- form for the tooltip, the short one for the button (Range.Short).
local function DistanceText(btn, short)
    local range = ns.range
    local token = range and L.TokenOf(btn.npcName, btn.questButton)
    if not token then return nil end
    local ok, text = pcall(short and range.Short or range.Text, token)
    return ok and text or nil
end
L.DistanceText = DistanceText

-- A button's tooltip, the live one's and the preview's (#98): s = { name,
-- friendly, distance, lines, clicks, quest, alertOn, hunt }, in the order it
-- always had, each part as the settings say. "Not seen yet" and "Alert on"
-- are state and always show; their instructions are click hints (Codex on
-- PR #102).
function L.FillTooltip(tt, s)
    if s.friendly then tt:AddLine(s.name, 0.2, 1, 0.2) else tt:AddLine(s.name, 1, 0.2, 0.2) end
    local clicks = StakeoutDB.tipClicks ~= false
    if s.distance and StakeoutDB.tipDistance ~= false then tt:AddLine("Distance: " .. s.distance, 1, 1, 1) end
    if StakeoutDB.tipProgress ~= false then
        for _, line in ipairs(s.lines or {}) do tt:AddLine(line, 0.7, 0.7, 0.7) end
    end
    if s.hunt then tt:AddLine("Not seen yet", 0.7, 0.7, 0.7) end
    if clicks then
        for _, line in ipairs(s.clicks or {}) do tt:AddLine(line, 0.7, 0.7, 0.7) end
    end
    if s.quest then
        if s.alertOn then
            tt:AddLine(clicks and "Alert on (Shift+right-click to stop)" or "Alert on", 1, 0.82, 0)
        elseif clicks then
            tt:AddLine("Shift+right-click: alert when one appears", 0.7, 0.7, 0.7)
        end
    end
end

-- While a button's tooltip is up, what it shows is read again twice a second,
-- and the tooltip rebuilt only when that changed. A plain frame, never the
-- protected button: its scripts can't change in combat.
local tooltipRefresh = CreateFrame("Frame")
tooltipRefresh:Hide()

-- What a button's tooltip shows now, and a key of it: the distance (only
-- when the tooltip shows one, so no range checks otherwise), the progress
-- and click lines, and the alert state (#94, read now: it changes in combat
-- too). The key changes whenever the tooltip would (#116).
local function TipState(btn)
    local distance = StakeoutDB.tipDistance ~= false and DistanceText(btn) or nil
    local quests = ns.quests
    local alertOn = btn.questButton and quests and type(quests.AlertOn) == "function"
        and quests.AlertOn(btn.npcName) and true or false
    local s = { name = btn.npcName, friendly = btn.friendly, distance = distance, lines = btn.tooltipLines,
                clicks = btn.clickLines, quest = btn.questButton, alertOn = alertOn, hunt = btn.hunt }
    local key = table.concat({ tostring(btn.npcName), tostring(btn.friendly), tostring(distance),
        table.concat(btn.tooltipLines or {}, "\n"), table.concat(btn.clickLines or {}, "\n"),
        tostring(btn.questButton), tostring(alertOn), tostring(btn.hunt) }, "\1")
    return s, key
end

local function BtnOnEnter(self)
    if self:IsForbidden() or not self.npcName then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    local s, key = TipState(self)
    L.FillTooltip(GameTooltip, s)
    GameTooltip:Show()
    tooltipRefresh.button, tooltipRefresh.key, tooltipRefresh.elapsed = self, key, 0
    tooltipRefresh:Show()
end

local function BtnOnLeave()
    tooltipRefresh.button = nil
    tooltipRefresh:Hide()
    GameTooltip:Hide()
end

tooltipRefresh:SetScript("OnUpdate", function(f, elapsed)
    f.elapsed = (f.elapsed or 0) + (elapsed or 0)
    if f.elapsed < 0.5 then return end
    f.elapsed = 0
    local btn = f.button
    -- Only while the tooltip is still the button's: another addon (or the
    -- game) may have taken it since.
    if not (btn and btn:IsShown() and GameTooltip:IsOwned(btn)) then
        f.button = nil
        f:Hide()
    elseif select(2, TipState(btn)) ~= f.key then
        BtnOnEnter(btn)
    end
end)

-- The hovered button's tooltip, rebuilt now when its state may have changed
-- (an alert toggled): not at the next half-second.
local function RefreshOpenTooltip(btn)
    if tooltipRefresh.button == btn and btn:IsShown() and GameTooltip:IsOwned(btn) then BtnOnEnter(btn) end
end

-- #94: a quest button's alert mark, from Quests.lua's state. Region
-- Show/Hide only, so it runs in combat too: after a toggle, and after the
-- quest side drops an alert (a record two buttons share hides on both).
local function RefreshAlertMarks()
    local quests = ns.quests
    local alertOn = quests and quests.AlertOn
    for _, btn in ipairs(targetButtons) do
        local on = btn.questButton and btn:IsShown() and type(alertOn) == "function" and alertOn(btn.npcName)
        btn.bell:SetShown(on and true or false)
    end
end

-- Which edge of a click the secure action runs on: the down edge when the
-- button's useOnKeyDown attribute, else the ActionButtonUseKeyDown CVar, says
-- so (SecureActionButton_ShouldUseOnKeyDown, SecureTemplates.lua:792; the
-- template passes no isSecureAction, so mouse clicks follow it too:
-- GlassActionBars measured down at 1 and up at 0, session 9, 70938).
local function ActsOnDown(btn)
    local fn = rawget(_G, "SecureActionButton_ShouldUseOnKeyDown")
    if type(fn) == "function" then return fn(btn) and true or false end
    local cvar = rawget(_G, "GetCVarBool")
    return type(cvar) == "function" and cvar("ActionButtonUseKeyDown") and true or false
end

-- #94: Shift+right-click on a quest button toggles its alert. It runs on the
-- edge the secure action runs on, so a Shift pressed or released between the
-- edges gives a target (no "shift-" lookup) or a toggle (shift-type2 runs
-- nothing), never both. Shift alone: with Ctrl or Alt too, the secure lookup
-- falls through as it always has, and nothing toggles. A Lua flag and region
-- Show/Hide: allowed in combat. self.npcName is what the button clicks (no
-- layout is applied in combat).
local function BtnPostClick(self, button, down)
    if button ~= "RightButton" or not self.questButton then return end
    if (down and true or false) ~= ActsOnDown(self) then return end
    if not IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown() then return end
    local quests = ns.quests
    if not (quests and type(quests.ToggleAlert) == "function") then return end
    local name = self.npcName
    local on = quests.ToggleAlert(name, self.questKeys)
    if on == true then
        Print("Alert on: %s. Shift+right-click again to stop.", name)
    elseif on == false then
        Print("Alert off: %s.", name)
    elseif on == "unnamed" then
        Print("Its name isn't known yet: Shift+right-click again once the button shows it.")
    else
        Print("%s isn't a quest target any more.", name)
    end
    RefreshAlertMarks()
    RefreshOpenTooltip(self)
end

-- The watch list shows a button for every detected name.
-- In any case (#86): a quest's name for an NPC can differ in capitals from the
-- one the game shows, which the watch list's button is keyed by (Codex). Both
-- callers pass a MacroSafeName, so never a secret.
function L.IsDetected(name)
    if detected[name] ~= nil then return true end
    if type(name) ~= "string" then return false end
    local key = Fold(name)
    for seen in pairs(detected) do
        if Fold(seen) == key then return true end
    end
    return false
end
-- With watchUnseen (#134) every watched name has its button, seen or not. A
-- quest's button for it stays away the whole time: one that gave way only at
-- the sighting would move the button under the cursor (Codex on #135).
local function IsWatchDisplayed(name)
    if L.IsDetected(name) then return true end
    return StakeoutDB.watchUnseen == true and type(name) == "string" and IsInNPCList(name)
end

-- What the frame should show, in order: group 1 is the watch list (the
-- detected names; with watchUnseen every watched name, #134), then the quest
-- targets Quests.lua asks for, friendlies (group 2) before enemies (group 3).
-- A quest name the watch list already shows is
-- left to the watch list; one that isn't shown there yet gets its own button.
local function DesiredButtons()
    local list = {}
    -- The names, by their folded form: seen or not, a button keeps its place,
    -- so a second click on it never lands on another NPC's.
    local names, keys, held = {}, {}, {}
    for name in pairs(detected) do
        names[#names + 1], keys[name] = name, Fold(name)
        held[keys[name]] = true
    end
    if StakeoutDB.watchUnseen then
        for _, name in ipairs(StakeoutDB.npcList) do
            -- A list saved by an older version can hold a name no macro line
            -- takes (#124), or one name in two cases (#86).
            if MacroSafeName(name) and not held[Fold(name)] then
                names[#names + 1], keys[name] = name, Fold(name)
                held[keys[name]] = true
            end
        end
    end
    table.sort(names, function(a, b)
        if keys[a] ~= keys[b] then return keys[a] < keys[b] end
        return a < b
    end)
    for _, name in ipairs(names) do
        local seen = detected[name]
        -- /targetexact picks a corpse of the name only when no live one is in
        -- reach (the `corpse` probe, FOREVER-PROBE.md). By default the click
        -- keeps it, so the player sees they're in the right place (#95);
        -- Skip dead mobs adds /cleartarget [dead], which leaves no target
        -- instead. The mark's [exists,nodead] never marks a corpse either way.
        local target = fmt("/cleartarget\n/targetexact %s%s", name,
            StakeoutDB.skipDead and "\n/cleartarget [dead]" or "")
        local entry = { group = 1, name = name, unit = seen and seen.unitId, macrotext = target, hunt = not seen }
        -- SetRaidTarget is forbidden to addon code here, so the mark is the
        -- player's click: left-click targets and marks in one press, as
        -- RestedXP's buttons do, and right-click only targets. /tm !N keeps
        -- the mark on a second click (/tm N would take it off: the `range`
        -- probe). [exists,nodead] skips the mark when the click ends with no
        -- live target: a bare /tm calls SetRaidTarget on no target anyway,
        -- the source of the "You can't do that right now" a spammed
        -- click gave once the mob was dead (RestedXP stays on the corpse).
        if StakeoutDB.enableMarking then
            entry.macrotext = fmt("%s\n/tm [exists,nodead] !%d", target, StakeoutDB.markerIndex)
            entry.macrotext2 = target
            entry.clicks = { "Left-click: target and mark", "Right-click: target only" }
        else
            entry.clicks = { "Left-click: target" }
        end
        if not seen then
            tinsert(entry.clicks, 1, "Click to look for it")
            entry.clicks[#entry.clicks + 1] = "No target: not in reach, or not up"
        end
        list[#list + 1] = entry
    end

    local quests = ns.quests
    local specs = quests and type(quests.ButtonSpecs) == "function" and quests.ButtonSpecs() or nil
    if type(specs) ~= "table" then return list end
    local taken = {}
    for _, group in ipairs({ { row = "friendly", n = 2 }, { row = "enemy", n = 3 } }) do
        for _, spec in ipairs(specs) do
            local row = spec.row == "friendly" and "friendly" or "enemy"
            if row == group.row and MacroSafeName(spec.name) and type(spec.macrotext) == "string"
                and not taken[spec.name] and not IsWatchDisplayed(spec.name) then
                taken[spec.name] = true
                list[#list + 1] = {
                    group = group.n, name = spec.name, unit = spec.unit, icon = spec.icon,
                    macrotext = spec.macrotext, macrotext2 = spec.macrotext2,
                    tooltip = spec.tooltip, clicks = spec.clicks, friendly = row == "friendly",
                    progress = spec.progress, progressMax = spec.progressMax, hunt = spec.hunt == true,
                    -- #94: Shift+right-click arms an alert for the button's
                    -- target, by its members' keys (Quests.lua's ToggleAlert).
                    quest = true, alertKeys = spec.alertKeys,
                }
            end
        end
    end
    return list
end

-- Everything a layout writes to the protected frame: the order, the groups,
-- the names and both macros. Portraits and tooltips are not in it.
local function Signature(list)
    local parts = {}
    for i, e in ipairs(list) do
        parts[i] = table.concat({ e.group, e.name, e.macrotext, e.macrotext2 or "", e.quest and "q" or "" }, "\31")
    end
    return table.concat(parts, "\30")
end

local function NewButton(i)
    local btn = CreateFrame("Button", "StakeoutBtn" .. i, targetFrame, "SecureActionButtonTemplate")
    btn:SetSize(BUTTON_SIZE, BUTTON_SIZE)
    -- Both edges: the client's secure handler acts on exactly one of
    -- them (ActionButtonUseKeyDown). Never set "typerelease".
    btn:RegisterForClicks("AnyUp", "AnyDown")
    btn:SetAttribute("type", "macro")
    L.BuildRegions(btn)
    btn:SetScript("OnEnter", BtnOnEnter)
    btn:SetScript("OnLeave", BtnOnLeave)
    -- Set here, out of combat: a protected button's scripts can't change in it.
    btn:SetScript("PostClick", BtnPostClick)

    tinsert(targetButtons, btn)
    return btn
end

-- Every region a button draws, on a target button or a preview one (#98).
-- The target frame's are made only by ApplyAttributes, out of combat.
function L.BuildRegions(btn)
    btn.icon = btn:CreateTexture(nil, "BACKGROUND")
    btn.icon:SetAllPoints(true)

    local ht = btn:CreateTexture(nil, "HIGHLIGHT")
    ht:SetAllPoints(true)
    ht:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    ht:SetBlendMode("ADD")
    btn.highlight = ht

    -- A quest button's name, under it: placed by PlaceButtons, written by
    -- UpdateButtonLooks. A watch button's is empty: the player typed those.
    btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.label:SetFontHeight(8)
    btn.label:SetWordWrap(false)
    -- The list layouts' regions (#88), dressed by DressButton. The whole
    -- name, the progress on the right, a dark backing so both read on bright
    -- ground, and the shadowed face shown until the real one is drawn.
    btn.nameText = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.nameText:SetWordWrap(false)
    btn.nameText:SetJustifyH("LEFT")
    btn.nameText:Hide()
    btn.progress = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.progress:SetWordWrap(false)
    btn.progress:SetJustifyH("RIGHT")
    btn.progress:Hide()
    btn.backing = btn:CreateTexture(nil, "BACKGROUND", nil, -1)
    btn.backing:SetAllPoints(btn)
    btn.backing:SetColorTexture(0, 0, 0, 0.5)
    btn.backing:Hide()
    -- #98: the distance, while the NPC is in sight (L.UpdateDistances).
    btn.dist = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.dist:SetWordWrap(false)
    btn.dist:SetJustifyH("RIGHT")
    btn.dist:SetShadowOffset(1, -1)
    btn.dist:Hide()
    btn.placeholder = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
    if btn.placeholder:SetTexture(L.PLACEHOLDER) == false then btn.placeholder:SetTexture(L.PLACEHOLDER_OLD) end
    btn.placeholder:SetDesaturated(true)
    btn.placeholder:SetAllPoints(btn.icon)
    btn.placeholder:Hide()
    -- The target's outline, both layouts: four one-pixel gold edges, shown
    -- and hidden by UpdateTargetRing (a region's Show/Hide works in combat).
    btn.ring = {}
    for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
                            { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
        local t = btn:CreateTexture(nil, "OVERLAY", nil, 7)
        t:SetColorTexture(1, 0.82, 0, 1)
        t:SetPoint(edge[1], btn, edge[1])
        t:SetPoint(edge[2], btn, edge[2])
        if edge[3] == "h" then t:SetHeight(1) else t:SetWidth(1) end
        t:Hide()
        btn.ring[#btn.ring + 1] = t
    end
    -- #94: the mark of an armed quest alert, at the picture's top right, so it
    -- follows both layouts. Shown and hidden by RefreshAlertMarks.
    btn.bell = btn:CreateTexture(nil, "OVERLAY", nil, 6)
    btn.bell:SetSize(L.BELL_SIZE, L.BELL_SIZE)
    btn.bell:SetPoint("CENTER", btn.icon, "TOPRIGHT", -2, -2)
    if btn.bell:SetTexture(L.BELL) == false then btn.bell:SetColorTexture(1, 0.82, 0, 1) end
    btn.bell:Hide()
    Theme.Button(btn)
end

-- A texture's mask, one at a time: the one it wears is kept on it
-- (tex.maskOn), so the right one comes off (Theme.Button, PutPortrait).
local function MaskWith(tex, mask)
    if tex.maskOn == mask then return end
    if tex.maskOn then tex:RemoveMaskTexture(tex.maskOn) end
    if mask then tex:AddMaskTexture(mask) end
    tex.maskOn = mask
end

-- The secure part: the buttons the list needs, their attributes, shown and
-- hidden. Every attribute is written for every button, so one that changes
-- role (a watch name, then a quest target) keeps nothing from the old one.
-- Runs only when the signature changed, out of combat.
local function ApplyAttributes(list)
    for _, btn in ipairs(targetButtons) do btn:Hide() end
    if #list == 0 then
        targetFrame:Hide()
        return
    end
    for i, e in ipairs(list) do
        local btn = targetButtons[i] or NewButton(i)
        -- The key mechanic: a secure macro targets the NPC by exact name.
        btn:SetAttribute("type", "macro")
        btn:SetAttribute("macrotext", e.macrotext)
        if e.macrotext2 then
            btn:SetAttribute("type2", "macro")
            btn:SetAttribute("macrotext2", e.macrotext2)
        else
            -- No right-click action: the secure handler falls back to "type".
            btn:SetAttribute("type2", nil)
            btn:SetAttribute("macrotext2", nil)
        end
        -- #94: Shift+right-click on a quest button toggles its alert
        -- (PostClick) and must run nothing secure. With Shift held the
        -- handler looks up shift-type2, *type2, shift-type*, *type*, then
        -- type: never type2, so without this it ran the LEFT macro (target
        -- and mark). "" is ATTRIBUTE_NOOP (SecureTemplates.lua:22). A watch
        -- button keeps the old fallback.
        btn:SetAttribute("shift-type2", e.quest and "" or nil)
        btn:Show()
    end
    targetFrame:Show()
end

-- A text's width in a font, from one hidden font string per font, on a plain
-- frame of its own: never a region on the protected target frame, so the
-- preview can measure in combat too (Codex on #98's plan).
local measurers = {}
local function TextWidth(font, text)
    local fs = measurers[font]
    if not fs then
        L.measureHost = L.measureHost or CreateFrame("Frame")
        L.measureHost:Hide()
        fs = L.measureHost:CreateFontString(nil, "OVERLAY", font)
        fs:Hide()
        measurers[font] = fs
    end
    fs:SetText(text)
    local w = fs:GetUnboundedStringWidth()
    return type(w) == "number" and w or 0
end
L.TextWidth = TextWidth

-- The rows' width and their status and distance columns', for the list
-- layouts: wide enough for every name whole and for any status a row can come
-- to show (its count at its end, "not seen", "turn in", "talk"), so a count
-- going up never pushes its name into "..." (Codex on the plan). A part the
-- flags hide takes no room (#98); with no names the rows are as narrow as
-- what's left.
local function RowGeometry(list, f)
    f = f or L.Flags()
    local status = 0
    if f.progress then
        for _, word in ipairs(L.STATUS_WORDS) do status = math.max(status, TextWidth("GameFontNormalSmall", word)) end
    end
    local name = 0
    for _, e in ipairs(list) do
        if f.names then name = math.max(name, TextWidth("GameFontHighlightSmall", e.name)) end
        if f.progress and type(e.progressMax) == "string" then
            status = math.max(status, TextWidth("GameFontNormalSmall", e.progressMax))
        end
    end
    status = math.ceil(status)
    local dist = f.distance and math.ceil(TextWidth("GameFontNormalSmall", L.DIST_SAMPLE)) or 0
    -- face (ROW_H - 4) at 2 px, 6 px, the name, 8 px, the status, 6 px; the
    -- distance with its own 6 px left of the status.
    local width = 2 + (ROW_H - 4) + 6 + (f.names and (math.ceil(name) + 8) or 0) + status
        + (dist > 0 and (dist + 6) or 0) + 6
    return math.min(ROW_W_MAX, f.names and math.max(ROW_W_MIN, width) or width), status, dist
end
L.RowGeometry = RowGeometry

-- A button's regions for a layout, the parts as the flags say. Out of combat
-- only on the target frame (anchors and sizes).
local function DressButton(btn, layout, status, dist, f)
    f = f or L.Flags()
    status, dist = status or 0, dist or 0
    local inset = btn.iconInset or 0
    local rows = layout ~= "icons"
    btn.icon:ClearAllPoints()
    btn.highlight:ClearAllPoints()
    btn.highlight:SetPoint("TOPLEFT", btn, "TOPLEFT", inset, -inset)
    btn.highlight:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -inset, inset)
    -- A row's face is a small square at its left: the row's own rounded
    -- mask would cut it wrongly, so it wears one of its own (Theme.Button).
    btn.faceMask = rows and btn.pictureMask or btn.iconMask
    if rows then
        local pad = math.max(2, inset)
        local face = ROW_H - 2 * pad
        btn.icon:SetPoint("LEFT", btn, "LEFT", pad, 0)
        btn.icon:SetSize(face, face)
        btn.progress:ClearAllPoints()
        btn.progress:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
        btn.progress:SetWidth(status)
        -- The distance left of the status (or at the right edge without it).
        btn.dist:ClearAllPoints()
        if status > 0 then
            btn.dist:SetPoint("RIGHT", btn.progress, "LEFT", -6, 0)
        else
            btn.dist:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
        end
        btn.dist:SetWidth(dist)
        btn.dist:SetFontHeight(10)
        btn.nameText:ClearAllPoints()
        btn.nameText:SetPoint("LEFT", btn.icon, "RIGHT", 6, 0)
        -- Right to the first column shown; with neither, to the row's edge:
        -- a hidden status can still hold text and take the name's room.
        if dist > 0 then
            btn.nameText:SetPoint("RIGHT", btn.dist, "LEFT", -8, 0)
        elseif status > 0 then
            btn.nameText:SetPoint("RIGHT", btn.progress, "LEFT", -8, 0)
        else
            btn.nameText:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
        end
    else
        btn.icon:SetPoint("TOPLEFT", btn, "TOPLEFT", inset, -inset)
        btn.icon:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -inset, inset)
        -- On the picture, at its bottom right, small (the bell has the top).
        btn.dist:ClearAllPoints()
        btn.dist:SetPoint("BOTTOMRIGHT", btn.icon, "BOTTOMRIGHT", 0, 1)
        btn.dist:SetWidth(0)
        btn.dist:SetFontHeight(9)
    end
    if btn.iconMask then
        MaskWith(btn.icon, btn.faceMask)
        if btn.portrait then MaskWith(btn.portrait, btn.faceMask) end
    end
    btn.label:SetShown(not rows and f.labels)
    btn.nameText:SetShown(rows and f.names)
    btn.progress:SetShown(rows and f.progress)
    btn.dist:SetShown(f.distance)
    btn.backing:SetShown(rows)
    if not rows then btn.placeholder:Hide() end
end
L.DressButton = DressButton

-- A group's title over its rows, made on demand, on its own container (the
-- target frame, or the preview's box: never one for the other).
local function GroupHeader(container, i)
    container.groupHeaders = container.groupHeaders or {}
    local h = container.groupHeaders[i]
    if not h then
        h = container:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        h:SetJustifyH("LEFT")
        container.groupHeaders[i] = h
    end
    return h
end

-- Where the buttons stand and how they're dressed: sizes and anchors only,
-- never an attribute, so a layout switch alone writes none. On the target
-- frame (container) out of combat; the preview passes its own box and
-- buttons. g: RowGeometry's { width, status, dist }; f: the flags.
local function PlaceButtons(list, layout, g, f, container, buttons)
    container, buttons, f, g = container or targetFrame, buttons or targetButtons, f or L.Flags(), g or {}
    local width, status, dist = g.width, g.status, g.dist
    for _, h in ipairs(container.groupHeaders or {}) do h:Hide() end
    if #list == 0 then return end

    if layout == "icons" then
        -- Each group starts a new line, and a line holds BUTTONS_PER_ROW. A
        -- quest line is taller by its labels, when they show.
        local spots, line, col, cols, group = {}, -1, L.BUTTONS_PER_ROW, 0, nil
        local y, lineHeight = 0, 0
        for i, e in ipairs(list) do
            if e.group ~= group or col == L.BUTTONS_PER_ROW then
                y = y + lineHeight
                line, col, group = line + 1, 0, e.group
                lineHeight = BUTTON_SIZE + BUTTON_PAD + ((e.group > 1 and f.labels) and L.LABEL_HEIGHT or 0)
            end
            spots[i] = { line = line, col = col, y = y }
            col = col + 1
            cols = math.max(cols, col)
        end
        local pitch  = BUTTON_SIZE + BUTTON_PAD
        local frameW = math.max(cols * pitch + BUTTON_PAD + 8, 90)
        container:SetSize(frameW, HEADER_HEIGHT + y + lineHeight + BUTTON_PAD + 4)
        local perLine = {}
        for _, sp in ipairs(spots) do perLine[sp.line] = (perLine[sp.line] or 0) + 1 end
        for i in ipairs(list) do
            local btn = buttons[i]
            -- Each line is centred in the frame (the widest keeps 6 px a side).
            local n = perLine[spots[i].line]
            local x = math.floor((frameW - (n * pitch - BUTTON_PAD)) / 2) + spots[i].col * pitch
            btn:SetSize(BUTTON_SIZE, BUTTON_SIZE)
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", container, "TOPLEFT", x, -(HEADER_HEIGHT + 2 + spots[i].y))
            -- A label is centred under its button and fits its pitch, except a
            -- button alone on its line, whose label may use the frame's width: a
            -- lone "Kul Tiras Sailor" fits whole.
            btn.label:ClearAllPoints()
            btn.label:SetPoint("TOP", btn, "BOTTOM", 0, -1)
            btn.label:SetWidth(n == 1 and frameW - 8 or pitch)
            btn.label:SetJustifyH("CENTER")
            DressButton(btn, layout, nil, nil, f)
        end
        return
    end

    -- The lists: a title per group, then its rows, `cols` to a line. A group
    -- always starts a new line; an odd last row takes the left column.
    local cols = layout == "list2" and 2 or 1
    local y, group, col, heads, used = HEADER_HEIGHT + 2, nil, 0, 0, 1
    -- Never narrower than its headings and the title (rows with no names can
    -- be; Codex on #98's plan).
    local minW = TextWidth("GameFontNormalSmall", "Stakeout") + 12
    for i, e in ipairs(list) do
        if e.group ~= group then
            if group then y = y + ROW_H + ROW_GAP end
            group, col, heads = e.group, 0, heads + 1
            local h = GroupHeader(container, heads)
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", container, "TOPLEFT", L.ROW_PAD + 2, -y)
            h:SetText(L.GROUP_NAMES[e.group] or "")
            h:Show()
            minW = math.max(minW, math.ceil(TextWidth("GameFontDisableSmall", L.GROUP_NAMES[e.group] or "")) + 2 * L.ROW_PAD + 4)
            y = y + L.GROUP_HEAD_H
        elseif col == cols then
            y, col = y + ROW_H + ROW_GAP, 0
        end
        local btn = buttons[i]
        btn:SetSize(width, ROW_H)
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", container, "TOPLEFT", L.ROW_PAD + col * (width + ROW_GAP), -y)
        DressButton(btn, layout, status, dist, f)
        col = col + 1
        used = math.max(used, col)
    end
    container:SetSize(math.max(minW, 2 * L.ROW_PAD + used * width + (used - 1) * ROW_GAP), y + ROW_H + 6)
end
L.PlaceButtons = PlaceButtons

-- A quest button's label: its name without the words it shares with another
-- quest button's ("Kul Tiras Sailor" and "Kul Tiras Marine" read "Sailor" and
-- "Marine"), or the whole name when nothing would be left. By words, so no
-- language's own rules are assumed.
local function ShortLabel(name, others)
    local shared = {}
    for _, other in ipairs(others) do
        if other ~= name then
            for word in other:gmatch("%S+") do shared[word] = true end
        end
    end
    local kept = {}
    for word in name:gmatch("%S+") do
        if not shared[word] then kept[#kept + 1] = word end
    end
    return #kept > 0 and table.concat(kept, " ") or name
end

-- The insecure part, on every refresh: who each button is for, its tooltip,
-- its label and its picture. The picture is the NPC's portrait while a unit
-- token shows it, then for the rest of the session wherever that name's button
-- is (a portrait, once drawn, is a still image); the button's icon until then.
--
-- One texture per name, drawn by SetPortraitTexture while a token shows the
-- NPC and moved onto whichever button has the name now, as RestedXP does: a
-- name's button changes place as the list changes, and a portrait can't be
-- copied from one texture to another. At most PORTRAIT_MAX are kept; a new
-- name takes the least recently used one that no button shows, and gets none
-- when every one is on a button.
local PORTRAIT_MAX = 30
local portraits, portraitCount = {}, 0   -- name -> texture
local portraitHome                       -- a hidden frame holding the unused ones
local portraitKeep                       -- while a layout is dressed: its names, whose faces stay

local function PortraitFor(name, create)
    local tex = portraits[name]
    if not tex and create then
        if portraitCount >= PORTRAIT_MAX then
            local oldName
            for n, t in pairs(portraits) do
                -- A face moving to another button is briefly on none: the
                -- names of the layout being dressed keep theirs (Codex on #90).
                if not t.shownOn and not (portraitKeep and portraitKeep[n])
                    and (not oldName or t.lastUsed < portraits[oldName].lastUsed) then oldName = n end
            end
            if oldName then
                tex, portraits[oldName] = portraits[oldName], nil
            else
                -- Every one is on a button: no new face, the button keeps
                -- its icon (Codex on #90: the cap must hold).
                return nil
            end
        end
        if not tex then
            portraitHome = portraitHome or CreateFrame("Frame")
            portraitHome:Hide()
            tex = portraitHome:CreateTexture(nil, "BACKGROUND")
            tex:Hide()
            portraitCount = portraitCount + 1
        end
        portraits[name] = tex
        tex.faceOf = name
    end
    if tex then tex.lastUsed = GetTime() end
    return tex
end

local function TakePortrait(btn)
    local tex = btn.portrait
    if not tex then return end
    MaskWith(tex, nil)
    tex:Hide()
    tex:SetParent(portraitHome)
    btn.portrait, tex.shownOn = nil, nil
    btn.icon:Show()
end

-- Over the button's icon, wherever the layout put it, and rounded like it
-- (Theme.Button, DressButton): moving the icon moves the face.
local function PutPortrait(btn, tex)
    if btn.portrait == tex then return end
    TakePortrait(btn)
    if tex.shownOn then TakePortrait(tex.shownOn) end
    tex:SetParent(btn)
    tex:SetDrawLayer("BACKGROUND", 1)
    tex:ClearAllPoints()
    tex:SetAllPoints(btn.icon)
    if btn.iconMask then MaskWith(tex, btn.faceMask or btn.iconMask) end
    tex:Show()
    btn.icon:Hide()
    btn.placeholder:Hide()
    btn.portrait, tex.shownOn = tex, btn
    L.Dim(tex, btn.dimFace)
end

-- An unseen watch button's picture in Icons (#134, Codex on #135), where no
-- name or "not seen" shows: grey and dark. Rows keep theirs: their text says
-- it. Texture and text changes only, so L.MarkUnseen runs in combat too.
function L.Dim(tex, on)
    on = on == true
    if (tex.dimmed or false) == on then return end
    tex.dimmed = on
    local v = on and 0.5 or 1
    tex:SetDesaturated(on)
    tex:SetVertexColor(v, v, v)
end
function L.MarkUnseen(btn, unseen, rows)
    btn.dimFace = unseen and not rows
    L.Dim(btn.icon, btn.dimFace)
    if btn.portrait then L.Dim(btn.portrait, btn.dimFace) end
end

-- A button's texts and what its tooltip says, from its entry: the live
-- buttons' and the preview's (#98). The picture is the caller's.
function L.LookButton(btn, e, questNames)
    btn.npcName = e.name
    btn.unit = e.unit
    btn.tooltipLines = e.tooltip
    btn.clickLines = e.clicks
    btn.friendly = e.friendly
    btn.label:SetText(e.group > 1 and ShortLabel(e.name, questNames) or "")
    -- A count or a word wins over "not seen": a hunt row that has "3/10"
    -- says so, its grey name and shadowed face say it's not seen.
    btn.nameText:SetText(e.name)
    L.LookSeen(btn, e, e.hunt == true)
end
function L.LookSeen(btn, e, hunt)
    btn.hunt = hunt
    if hunt then btn.nameText:SetTextColor(0.65, 0.65, 0.65) else btn.nameText:SetTextColor(1, 1, 1) end
    btn.progress:SetText(e.progress or (hunt and "not seen") or "")
end

-- The picture with no face: the icon; in a list, the shadowed face, unless
-- the portraits are off (#98: then the icon there too).
function L.NoFace(btn, e, rows, portraitsOn)
    btn.icon:SetTexture(e.icon or GetButtonIcon())
    if rows and portraitsOn then
        btn.icon:Hide()
        if e.friendly then
            btn.placeholder:SetVertexColor(0.42, 0.36, 0.28)
        else
            btn.placeholder:SetVertexColor(0.30, 0.33, 0.38)
        end
        btn.placeholder:Show()
    else
        btn.placeholder:Hide()
        btn.icon:Show()
    end
end

local function UpdateButtonLooks(list, layout)
    local rows = layout ~= nil and layout ~= "icons"
    local portraitsOn = L.Live().portraits
    local questNames, wanted = {}, {}
    for _, e in ipairs(list) do
        wanted[e.name] = true
        if e.group > 1 then questNames[#questNames + 1] = e.name end
    end
    -- Faces of names leaving the layout go back first, so a new name can
    -- take one of them even when the cache is full (Codex on #90).
    for _, btn in ipairs(targetButtons) do
        if btn.portrait and not wanted[btn.portrait.faceOf] then TakePortrait(btn) end
    end
    portraitKeep = wanted
    for i, e in ipairs(list) do
        local btn = targetButtons[i]
        L.LookButton(btn, e, questNames)
        L.MarkUnseen(btn, e.group == 1 and btn.hunt, rows)
        -- The face is cached whether the portraits show or not (#98): turned
        -- back on, the buttons have them.
        local seen = e.unit and ReadNPC(e.unit) == e.name
        local portrait = PortraitFor(e.name, seen)
        if seen and portrait then SetPortraitTexture(portrait, e.unit) end
        if portrait and portraitsOn then
            PutPortrait(btn, portrait)
        else
            TakePortrait(btn)
            -- A row without a face yet shows the shadowed one; the icons keep
            -- the player's chosen icon. The icon itself is never tinted.
            L.NoFace(btn, e, rows, portraitsOn)
        end
        -- #94: what Shift+right-click arms. Out of combat, with the applied
        -- attributes, so it matches what the button clicks.
        btn.questButton, btn.questKeys = e.quest == true, e.alertKeys
    end
    for i = #list + 1, #targetButtons do targetButtons[i].questButton = false end
    RefreshAlertMarks()
    portraitKeep = nil
    -- Buttons the layout no longer uses give their faces back, so a hidden
    -- button never pins one (Codex on #90).
    for i = #list + 1, #targetButtons do TakePortrait(targetButtons[i]) end
end

-- The signature of the layout on the frame now: nil until one is applied. A
-- refresh that wanted a change in combat applies nothing and leaves it alone.
-- appliedList is that layout's list, button by button.
-- appliedLayout and appliedWidth are what PlaceButtons last did: placement
-- runs again on a new signature, a new layout, or rows that must grow, and
-- only a new signature writes attributes.
local lastApplied, appliedList
local appliedLayout, appliedWidth, appliedStatus
local pendingRefresh = false
-- What the buttons show (#98) is applied with the placement: L.applied and
-- L.appliedKey, written only when PlaceButtons runs (out of combat).

-- The target's outline: on the shown button whose name is the live target's,
-- in both layouts. btn.npcName is what the secure button clicks, also while a
-- new layout waits for combat to end. Show/Hide only: safe in combat.
local function UpdateTargetRing()
    local name = ReadNPC("target")
    for _, btn in ipairs(targetButtons) do
        local on = name ~= nil and btn:IsShown() and btn.npcName == name
        for _, t in ipairs(btn.ring) do t:SetShown(on) end
    end
end

local function RenderTargetFrame()
    local list = DesiredButtons()
    local signature = Signature(list)
    local layout = CurrentLayout()
    local flags = L.Flags()
    local key = L.Key(flags)
    local width, status, dist
    if layout ~= "icons" then width, status, dist = RowGeometry(list, flags) end
    local changed = signature ~= lastApplied
    if changed then
        ApplyAttributes(list)
        lastApplied, appliedList = signature, list
    end
    if changed or layout ~= appliedLayout or key ~= L.appliedKey
        or (width and (width > (appliedWidth or 0) or status > (appliedStatus or 0))) then
        PlaceButtons(list, layout, { width = width, status = status, dist = dist }, flags)
        appliedLayout, appliedWidth, appliedStatus = layout, width, status
        L.applied, L.appliedKey = flags, key
        FitScale()
    end
    L.appliedUnseen = StakeoutDB.watchUnseen == true
    UpdateButtonLooks(list, layout)
    -- After the looks: a reused button has its new NPC's name by now, so it
    -- never shows the old one's distance (Codex on #98's code).
    if L.applied and L.applied.distance then L.UpdateDistances(targetButtons, layout ~= "icons") end
    UpdateTargetRing()
end

-- #98: each shown button's distance, short ("30", "40+"; " yd" in a list),
-- blank while no token shows its NPC (a hunt button, one out of sight).
-- Text only: allowed on the protected frame's regions in combat.
function L.UpdateDistances(buttons, rows)
    for _, btn in ipairs(buttons) do
        if btn:IsShown() and btn.npcName then
            local t = DistanceText(btn, true)
            btn.dist:SetText(t and (rows and (t .. " yd") or t) or "")
        end
    end
end
-- Twice a second, while the live frame shows distances: the flag applied to
-- it, not the saved one, so turning it off in combat never freezes a number
-- that still shows (Codex on #98's plan). A plain frame, not protected.
L.driver = CreateFrame("Frame")
L.driver:SetScript("OnUpdate", function(f, elapsed)
    f.t = (f.t or 0) + (elapsed or 0)
    if f.t < 0.5 then return end
    f.t = 0
    if not (L.applied and L.applied.distance and targetFrame and targetFrame:IsShown()) then return end
    L.UpdateDistances(targetButtons, appliedLayout ~= nil and appliedLayout ~= "icons")
end)

-- A sighting draws the NPC's face into its name's cache at once, combat or
-- not, while the token still shows it: an NPC first seen mid-fight is often
-- gone when the fight ends (Codex on #90). Called from the sightings
-- themselves (the watch list's Sighted, Quests.lua's Hold), never through
-- DesiredButtons, whose quest selection would remember the wrong incumbents.
-- Out of combat a button already showing this name gets the cached face at
-- once. In combat the buttons keep the layout applied before it; such a
-- button gets the face on its own icon, a texture change, which the client
-- allows a protected frame's regions in combat (porting guide, 70959). The
-- cache texture moves onto the button after combat.
local function CacheFace(name, unit)
    if type(name) ~= "string" or type(unit) ~= "string" or ReadNPC(unit) ~= name then return end
    local tex = PortraitFor(name, true)
    if not tex then return end
    SetPortraitTexture(tex, unit)
    -- Cached either way; shown only with the portraits on the live frame
    -- (#98: the applied flag, so one turned on in combat waits for the rest).
    if not appliedList or not L.Live().portraits then return end
    local combat = InCombatLockdown()
    for i, e in ipairs(appliedList) do
        local btn = targetButtons[i]
        if e.name == name and btn and btn:IsShown() and btn.portrait ~= tex then
            if combat then
                -- A region's texture and Show/Hide: allowed in combat. A
                -- row's placeholder gives way to the face.
                SetPortraitTexture(btn.icon, unit)
                if not btn.portrait then
                    btn.placeholder:Hide()
                    btn.icon:Show()
                end
            else
                -- Out of combat the cached face goes on now: a sighting that
                -- changes nothing else refreshes no button (Codex on #88).
                PutPortrait(btn, tex)
            end
        end
    end
end

-- Every change to the buttons comes through here. The frame is protected, so
-- in combat this only notes that a refresh is owed; OnCombatEnd refreshes.
local function RefreshTargetFrame()
    if not targetFrame then return end
    if InCombatLockdown() then
        pendingRefresh = true
        -- Seen or not shows at once on the watch buttons already there (#134):
        -- textures and texts, never the secure part. By the setting applied to
        -- them, not the saved one: turned off in combat, they stay until it
        -- ends (Codex on #135).
        if L.appliedUnseen then
            local rows = appliedLayout ~= nil and appliedLayout ~= "icons"
            for i, e in ipairs(appliedList or {}) do
                if e.group == 1 then
                    local unseen = not L.IsDetected(e.name)
                    L.LookSeen(targetButtons[i], e, unseen)
                    L.MarkUnseen(targetButtons[i], unseen, rows)
                end
            end
        end
        return
    end
    pendingRefresh = false
    RenderTargetFrame()
end

-- The target frame's layout (#88): Icons, List or List, two columns. Only
-- placement and regions change, never a button's attributes; in combat the
-- frame is protected, so the switch applies when combat ends.
local configFrame
local function ShowLayoutChoice()
    local dd = configFrame and configFrame.layoutDropdown
    if dd then UIDropDownMenu_SetText(dd, LAYOUT_LABELS[CurrentLayout()]) end
end

local function SetLayout(layout)
    if not LAYOUT_LABELS[layout] then return false end
    SetConfig("layout", layout)
    RefreshTargetFrame()
    ShowLayoutChoice()
    if L.OnLooksChanged then L.OnLooksChanged() end   -- the Customize preview (#98)
    return true
end

-------------------------------------------------------------------------------
-- Detection
--
-- A watched NPC is "detected" while one of its nameplates is up, while the
-- target or mouseover shows it, or for LINGER seconds after it was last seen.
-- Deaths come from UNIT_DIED (the combat log is closed to addons on this
-- client), matched by GUID: an entry holds every GUID seen under its name, so
-- one death never ends the detection of a second NPC with the same name.
--
-- entry.unitId is only the last token it was seen on (for the portrait). It is
-- never evidence of presence: a later sighting overwrites it.
-------------------------------------------------------------------------------
local LINGER = 10
-- An NPC that left stays quiet this long before it can alert again, so a
-- plate flickering at the edge of range doesn't alert over and over. A death
-- re-arms it at once.
local REARM = 60

-- [name] = the GUIDs of its last ended detection, while its quiet runs: a
-- UNIT_DIED for one, arriving after the plate is gone, still re-arms the alert
-- at once. Only that detection's (#113): an older spawn's death can't cut a
-- newer one's quiet: the next detection's end replaces them. Dropped when the
-- quiet ends, and on remove, clear and reset.
local quietGuids = {}

-- announced[name]: nil = armed; a number = quiet until that time; true = the
-- alert for the current detection has played.
-- The alert itself: the chat line, the flash and the sound, as the settings
-- say. The watch list's (Alert) and an armed quest target's (Quests.lua, #94).
local announceTimes = {}   -- [name] = when it last alerted: the test seam and StakeoutProbe's `alert`
local function Announce(name)
    announceTimes[name] = GetTime()
    Print("Detected: %s", name)
    if StakeoutDB.flashOnFind then FlashClientIcon() end
    if StakeoutDB.soundOnFind then PlayAlertSound() end
end

-- Whether it played: the quests skip their own alert for a name this very
-- sighting announced (#94, one alert per arrival).
local function Alert(name)
    local quiet = announced[name]
    if quiet == true or (quiet and GetTime() < quiet) then return false end
    announced[name] = true
    Announce(name)
    return true
end

-- A detection ends: quiet for REARM, then the next sighting alerts again.
-- One that saw a death re-arms at once instead.
local function EndDetection(name)
    local entry = detected[name]
    detected[name] = nil
    local quiet = not (entry and entry.sawDeath)
    announced[name] = quiet and (GetTime() + REARM) or nil
    quietGuids[name] = quiet and entry and next(entry.guids) and entry.guids or nil
end

local function Sighted(name, guid, unit, isPlate)
    local entry = detected[name]
    local isNew = not entry
    if isNew then
        entry = { plates = {}, guids = {} }
        detected[name] = entry
    end
    if guid then entry.guids[guid] = true end
    if isPlate then entry.plates[unit] = guid or true end
    entry.unitId = unit
    entry.lastSeen = GetTime()
    CacheFace(name, unit)
    -- Only a new name changes the buttons; rebuilding on every mouseover
    -- would also hide the tooltip of a hovered button.
    if isNew then
        RefreshTargetFrame()
        local played = Alert(name)
        -- The unit it played for: the quests don't alert for it again when
        -- the same NPC gains a plate later in this detection (Codex on #99).
        if played and guid then entry.alertedGuids = { [guid] = true } end
        return played
    end
    return false
end

local function CheckUnit(unit, isPlate)
    local name, guid = ReadNPC(unit)
    local announcedNow = false
    if name and IsInNPCList(name) then
        announcedNow = Sighted(name, guid, unit, isPlate)
    end
    -- Quest targets see every unit, watched or not (Quests.lua, when loaded).
    -- They're told whether the watch list just alerted for this sighting.
    local quests = ns.quests
    if quests and quests.OnUnit then quests.OnUnit(unit, isPlate, name, guid, announcedNow) end
end

-- Everything that counts as presence: the plates, the target, the mouseover.
local function Rescan()
    for _, plate in ipairs(GetNamePlates() or {}) do
        if plate.namePlateUnitToken then CheckUnit(plate.namePlateUnitToken, true) end
    end
    CheckUnit("target", false)
    CheckUnit("mouseover", false)
end

-- The target or mouseover shows a live NPC of this name right now.
local function StillVisible(name)
    return ReadNPC("target") == name or ReadNPC("mouseover") == name
end

-- Drop plate tokens that no longer show the NPC (a missed
-- NAME_PLATE_UNIT_REMOVED must not keep a button forever), then entries with
-- no plate that neither the target nor the mouseover shows and that were last
-- seen more than LINGER seconds ago.
local function Sweep()
    local now, changed = GetTime(), false
    for name, entry in pairs(detected) do
        local hadPlates = next(entry.plates) ~= nil
        for token, held in pairs(entry.plates) do
            local seen, guid = ReadNPC(token)
            if seen ~= name then
                entry.plates[token] = nil
            elseif guid ~= held then
                -- The token shows another spawn of this name (a plate reused
                -- without a removal, #114): it holds that one now, so a late
                -- death of the old one can't take this live plate away. An
                -- unreadable GUID holds `true`: not known to be the old one.
                -- Same detection, so no new alert.
                entry.plates[token] = guid or true
                if guid then entry.guids[guid] = true end
            end
        end
        if hadPlates and not next(entry.plates) then entry.lastSeen = 0 end
        if not next(entry.plates) then
            if StillVisible(name) then
                entry.lastSeen = now
            elseif now - (entry.lastSeen or 0) > LINGER then
                EndDetection(name)
                changed = true
            end
        end
    end
    -- A quiet that ran out: those GUIDs can't affect an alert any more.
    for name in pairs(quietGuids) do
        local quiet = announced[name]
        if type(quiet) ~= "number" or now >= quiet then quietGuids[name] = nil end
    end
    if changed then RefreshTargetFrame() end
end

local function PlateRemoved(token)
    for _, entry in pairs(detected) do
        if entry.plates[token] then
            entry.plates[token] = nil
            if entry.unitId == token then entry.unitId = nil end
            -- Out of plate range: gone at once, unless the target or the
            -- mouseover still shows it (Sweep checks).
            if not next(entry.plates) then entry.lastSeen = 0 end
        end
    end
    Sweep()
    local quests = ns.quests
    if quests and quests.OnPlateRemoved then quests.OnPlateRemoved(token) end
end

local function UnitDied(guid)
    -- IsSecret first: comparing a secret, even to nil, throws.
    if IsSecret(guid) or guid == nil then return end
    -- A watched NPC whose detection just ended died: its respawn should
    -- alert, so the quiet ends now.
    for name, guids in pairs(quietGuids) do
        if guids[guid] then
            quietGuids[name] = nil
            if not detected[name] then announced[name] = nil end
        end
    end
    local changed, sweep = false, false
    for name, entry in pairs(detected) do
        if entry.guids[guid] then
            entry.guids[guid] = nil
            entry.sawDeath = true
            local hadPlates = next(entry.plates) ~= nil
            for token, g in pairs(entry.plates) do
                if g == guid then
                    -- The token may show another spawn of the name by now (a
                    -- plate reused before the sweep saw it, #114, Codex on
                    -- #127): a live one of this name isn't the one that died,
                    -- so the plate follows it, as the sweep would.
                    local seen, now = ReadNPC(token)
                    if seen == name and now ~= guid then
                        entry.plates[token] = now or true
                        if now then entry.guids[now] = true end
                    else
                        entry.plates[token] = nil
                    end
                end
            end
            if not next(entry.plates) and not next(entry.guids) then
                detected[name] = nil
                announced[name] = nil   -- a respawn alerts again
                changed = true
            elseif hadPlates and not next(entry.plates) then
                -- The death took its last plate, but another NPC of this name
                -- was seen and hasn't died: as for a removed plate, it ends
                -- now unless the target or the mouseover shows one (Codex on
                -- #127: it lingered otherwise).
                entry.lastSeen = 0
                sweep = true
            end
        end
    end
    if sweep then
        Sweep()   -- refreshes the frame itself when it ends one
    end
    if changed then RefreshTargetFrame() end
    local quests = ns.quests
    if quests and quests.OnUnitDied then quests.OnUnitDied(guid) end
end

-- The 1 s ticker: the watch list's expiry, then the quest targets' own.
local function Tick()
    Sweep()
    local quests = ns.quests
    if quests and quests.Tick then quests.Tick() end
end

-- Detections are keyed by the name as seen, which can differ in case from
-- the list's (#86): every key that folds to the same name goes.
local function ForgetNPC(name)
    local key = Fold(name)
    for seen in pairs(detected) do
        if Fold(seen) == key then detected[seen] = nil end
    end
    for seen in pairs(announced) do
        if Fold(seen) == key then announced[seen] = nil end
    end
    -- And the GUIDs it saw: a late UNIT_DIED for one would otherwise re-arm
    -- the alert of the next watch of that name (Codex on #86).
    for seen in pairs(quietGuids) do
        if Fold(seen) == key then quietGuids[seen] = nil end
    end
    RefreshTargetFrame()
end

-- Reset and clear: the identities go with the detections, before the rescan
-- (#113).
local function ResetDetections()
    wipe(detected)
    wipe(announced)
    wipe(quietGuids)
    RefreshTargetFrame()
    Rescan()
end

-------------------------------------------------------------------------------
-- Watch-list import / export
--
-- The watch list does not survive a restart on this client, so it can be
-- exported as `/stakeout add A; B; C` lines (each fits a 255-character macro)
-- and pasted back in one go.
-------------------------------------------------------------------------------
local MACRO_LINE_MAX = 255
local EXPORT_PREFIX  = "/stakeout add "

-- The first `bytes` bytes of a UTF-8 string, never cutting a character.
local function Clip(text, bytes)
    local clipped = text:sub(1, bytes)
    -- Drop a trailing multibyte character only if the cut left it incomplete.
    local lead = clipped:find("[\192-\255][\128-\191]*$")
    if lead then
        local b = clipped:byte(lead)
        local length = (b >= 240 and 4) or (b >= 224 and 3) or 2
        if #clipped - lead + 1 < length then clipped = clipped:sub(1, lead - 1) end
    end
    return clipped
end

-- "A; B ;; C" -> { "A", "B", "C" }, trimmed, blanks and repeats dropped.
local function ParseNames(text)
    local names, seen = {}, {}
    for part in ((text or "") .. ";"):gmatch("([^;]*);") do
        local name = part:trim()
        if name ~= "" and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return names
end

-- A name the watch list takes and writes out (#124): one that fits a
-- /targetexact line as it is (MacroSafeName: no longer than NAME_MAX, no
-- control character, so no line break that would start a second macro
-- command), and no ";", which would split it in two when its add line is read
-- back. Accents and other punctuation are fine.
local function ListableName(name)
    return MacroSafeName(name) and not name:find(";", 1, true)
end

local function ExportLines(list, maxLen)
    maxLen = maxLen or MACRO_LINE_MAX
    local lines, current = {}, nil
    for _, name in ipairs(list) do
        -- A name that can't be written as it is gets left out, alone. AddNames
        -- refuses them; this covers lists that arrive another way (an older
        -- SavedVariables file).
        if ListableName(name) then
            local candidate = current and (current .. "; " .. name) or (EXPORT_PREFIX .. name)
            if current and #candidate > maxLen then
                lines[#lines + 1] = current
                candidate = EXPORT_PREFIX .. name
            end
            current = candidate
        end
    end
    if current then lines[#lines + 1] = current end
    return lines
end

local RefreshNPCList   -- defined with the config GUI

-------------------------------------------------------------------------------
-- The watch list in character macros
--
-- A backup of the list: SavedVariables didn't load back before build 70009,
-- but character macros survive a restart (#2). Once the player turns this on
-- (/stakeout macro on, or the config checkbox), every change to the list is
-- written into character macros named "Stakeout List", "Stakeout List 2", ...
-- and read back at login. Each body is the marker line, then one
-- `/stakeout add` line, so clicking one works too: macro lines starting with
-- "#" are ignored when it runs.
--
-- Whether the macro exists IS the setting: it survives even a restart whose
-- settings fail to load, so turning this off deletes the macros.
--
-- Ownership is the MACRO_MARK first line, never the name or a `/stakeout add`
-- body: players are told to paste export lines into macros of their own, and
-- the client allows two macros with one name (measured). Character macros are
-- scanned one by one rather than trusting GetMacroIndexByName, which returns
-- only one of several same-named macros. A macro that isn't ours is never
-- edited or deleted.
-------------------------------------------------------------------------------
local MACRO_NAMES = { "Stakeout List", "Stakeout List 2", "Stakeout List 3" }
local MACRO_ICON  = "INV_MISC_QUESTIONMARK"
local MACRO_MARK  = "#stakeout"
local MACRO_EMPTY = MACRO_MARK      -- an empty list keeps the macro (the setting)
local MACRO_ADD_MAX = MACRO_LINE_MAX - #MACRO_MARK - 1
local CHARACTER_MACRO_FIRST = 121   -- measured: character macros follow 120 account slots
local macroMode = false             -- mirror the list into the macros
local macroSyncPending = false      -- a change made in combat, written when it ends
local macrosRestored = false        -- the login restore found our macro (or we own it now)
-- Whether the client has loaded the character macros. Until it has, no macro
-- is written: one created early would be a twin of the real one still
-- loading, and folding the two later can resurrect names the player removed.
local macrosKnown = false
-- A `macro on` (true) or `off` (false) waiting for the macros to load, or for
-- combat to end; nil when none is.
local macroModePending = nil
-- What the player did before our macro was read (#110). The macro holds the
-- list as it was at login, so its names merge in under these edits, never over
-- them: `removed` holds the folded names removed, `cleared` a clear (which
-- covers every name in it), and `choice` the last `macro on` or `off`, which an
-- arriving macro doesn't overturn. The edits filter only the automatic login
-- restore, never a backup the player adopts with `macro on` (Codex on #125).
local early = { removed = {}, cleared = false, choice = nil }

local function IsOurBody(body)
    return type(body) == "string" and
        (body == MACRO_MARK or body:sub(1, #MACRO_MARK + 1) == MACRO_MARK .. "\n")
end

-- Every character macro with this name: the indices of ours (ascending), and
-- whether one that isn't ours has it too.
local function FindMacros(name)
    local ours, foreign = {}, false
    local ok, _, numCharacter = pcall(GetNumMacros)
    if not ok or type(numCharacter) ~= "number" then return ours, foreign end
    for idx = CHARACTER_MACRO_FIRST, CHARACTER_MACRO_FIRST + numCharacter - 1 do
        local okInfo, macroName = pcall(GetMacroInfo, idx)
        if okInfo and macroName == name then
            local okBody, body = pcall(GetMacroBody, idx)
            if okBody and IsOurBody(body) then ours[#ours + 1] = idx else foreign = true end
        end
    end
    return ours, foreign
end

local function WriteMacro(name, body)
    local ours, foreign = FindMacros(name)
    if ours[1] then
        -- Extra copies of ours go, highest index first so ours[1] stays valid.
        for k = #ours, 2, -1 do pcall(DeleteMacro, ours[k]) end
        return (pcall(EditMacro, ours[1], nil, nil, body))
    end
    -- One of the player's own holds the name: don't add a confusing twin.
    if foreign then return false end
    local ok, created = pcall(CreateMacro, name, MACRO_ICON, body, true)
    return ok and created ~= nil and created ~= 0
end

local function DeleteOurMacros(name)
    local ours = FindMacros(name)
    for k = #ours, 1, -1 do pcall(DeleteMacro, ours[k]) end
end

-- Macro warnings are printed when their kind changes, not on every list
-- change (the overflow text names the left-out NPCs, so it changes on
-- every add).
local lastMacroWarning
local function MacroWarning(kind, text)
    if kind and kind ~= lastMacroWarning then Print(text) end
    lastMacroWarning = kind
end

-- Merge the names in every copy of our macros into the list; returns how many
-- were new. Reading every copy matters: the client allows duplicate names.
-- With `filter`, a name the player removed (or cleared) before the macro was
-- read stays out.
local function MergeMacroNames(filter)
    local added = 0
    for _, name in ipairs(MACRO_NAMES) do
        for _, idx in ipairs((FindMacros(name))) do
            local ok, body = pcall(GetMacroBody, idx)
            if ok and type(body) == "string" then
                for line in (body .. "\n"):gmatch("([^\n]*)\n") do
                    local rest = line:match("^%s*/stakeout add%s+(.+)$")
                    if rest then
                        for _, n in ipairs(ParseNames(rest)) do
                            local dropped = filter and (early.cleared or early.removed[Fold(n)])
                            if ListableName(n) and not dropped and AddNPC(n) then
                                added = added + 1
                            end
                        end
                    end
                end
            end
        end
    end
    return added
end

-- Write the list into the macros. Returns true when Stakeout List holds it.
local function SyncMacros()
    if not macroMode then return false end
    -- Macros can't be written in combat; the change is written when it ends.
    -- Said once, because a session that ends before combat does loses it.
    if InCombatLockdown() then
        if not macroSyncPending then
            Print("The Stakeout List macro will be updated when combat ends.")
        end
        macroSyncPending = true
        return false
    end
    macroSyncPending = false

    local lines = ExportLines(StakeoutDB.npcList, MACRO_ADD_MAX)
    -- The first macro is the setting. If it can't be written, write none: a
    -- "Stakeout List 2" alone would take a slot and never be read or updated.
    local first = lines[1] and (MACRO_MARK .. "\n" .. lines[1]) or MACRO_EMPTY
    if not WriteMacro(MACRO_NAMES[1], first) then
        for i = 2, #MACRO_NAMES do DeleteOurMacros(MACRO_NAMES[i]) end
        MacroWarning("blocked", "|cffff6666Couldn't write the Stakeout List macro.|r Your character macro slots may be " ..
            "full, or one of yours already uses that name.")
        return false
    end
    local failed = false
    for i = 2, #MACRO_NAMES do
        if lines[i] then
            if not WriteMacro(MACRO_NAMES[i], MACRO_MARK .. "\n" .. lines[i]) then failed = true end
        else
            DeleteOurMacros(MACRO_NAMES[i])
        end
    end

    local kind, warning
    if failed then
        kind = "partial"
        warning = "|cffff6666Couldn't write all the Stakeout List macros|r (character macro slots full?); " ..
            "part of the list won't come back after a restart."
    elseif #lines > #MACRO_NAMES then
        local left = {}
        for i = #MACRO_NAMES + 1, #lines do
            for _, n in ipairs(ParseNames(lines[i]:sub(#EXPORT_PREFIX + 1))) do left[#left + 1] = n end
        end
        kind = "overflow"
        warning = fmt("|cffffcc00Too many NPCs for %d macros; these won't come back after a restart:|r %s",
            #MACRO_NAMES, table.concat(left, ", "))
    end
    MacroWarning(kind, warning)
    return true
end

-- Adopt our macro if it is there: merge its names into the list, turn macro
-- mode on, and write back any names added before it was found (macros can
-- load after login). Returns whether it was there.
-- After a `macro off` typed before it loaded (#110), its names are still
-- merged, but the macro isn't adopted: the off is carried out instead, once
-- the macros are known and out of combat.
-- `byPlayer`: from `macro on`, which adopts the backup whole.
local function RestoreFromMacros(byPlayer)
    if not FindMacros(MACRO_NAMES[1])[1] then return false end
    macrosRestored = true
    local added = MergeMacroNames(not byPlayer)
    if added > 0 then
        Print("Restored %d NPC%s from your Stakeout List macro.", added, added == 1 and "" or "s")
        Rescan()
        if StakeoutDB.watchUnseen then RefreshTargetFrame() end
    end
    if early.choice == false then
        macroModePending = false
        RefreshNPCList()
        return true
    end
    macroMode = true
    RefreshNPCList()
    SyncMacros()
    return true
end

-- Returns whether macro mode is on afterwards.
local function SetMacroMode(on)
    if InCombatLockdown() then
        Print("Macros can't be changed in combat; try again when it ends.")
        return macroMode
    end
    early.choice = on
    if not macrosKnown then
        -- Carried out once they have: either way, acting now would race the
        -- macro still loading (a twin, or a delete that misses it).
        macroModePending = on
        if on then
            Print("Your macros haven't loaded yet; Stakeout will turn this on as soon as they have.")
        else
            Print("Your macros haven't loaded yet; Stakeout will stop keeping the list in a macro, and " ..
                "delete the Stakeout List macros, as soon as they have.")
        end
        return macroMode
    end
    macroModePending = nil
    if on then
        -- A macro of ours may already be there: adopt it and merge, rather
        -- than write over it.
        -- Never filtered by the login's edits: a waiting `macro on` runs only
        -- after the login restore has read the macro, or found none.
        if not RestoreFromMacros(true) then
            macroMode = true
            macroMode = SyncMacros()
            macrosRestored = macroMode
        end
        if macroMode then
            Print("Your watch list is now kept in the character macro |cff00ff00Stakeout List|r and " ..
                "comes back by itself at login.")
        end
    else
        macroMode = false
        lastMacroWarning = nil
        for _, name in ipairs(MACRO_NAMES) do DeleteOurMacros(name) end
        Print("Stopped keeping the watch list in a macro; the Stakeout List macros were deleted.")
    end
    RefreshNPCList()
    return macroMode
end

-- Carry out a `macro on` or `off` that waited for the macros to load - and, if
-- they loaded in combat, for combat to end: it stays pending until it can run.
local function ApplyPendingMacroMode()
    if macroModePending == nil or not macrosKnown or InCombatLockdown() then return end
    local on = macroModePending
    macroModePending = nil
    SetMacroMode(on)
end

local function AddNames(text)
    local added, already = {}, {}
    for _, name in ipairs(ParseNames(text)) do
        -- A refused name is shown on one line: control characters become
        -- spaces (one byte for one, so Clip still cuts whole characters).
        if #name > NAME_MAX then
            Print("|cffff6666Too long to be an NPC name (over %d characters):|r %s...", NAME_MAX,
                Clip((name:gsub("%c", " ")), 40))
        elseif not ListableName(name) then
            Print("|cffff6666Not an NPC name (it holds a line break or another control character):|r %s",
                Clip((name:gsub("%c", " ")), 40))
        elseif AddNPC(name) then
            added[#added + 1] = name
        else
            already[#already + 1] = name
        end
    end
    if #added > 0 then
        Print("|cff00ff00Added:|r %s  (total: %d)", table.concat(added, ", "), #StakeoutDB.npcList)
        Rescan()
        -- An unseen name's button (#134): the rescan refreshes only for a sighting.
        if StakeoutDB.watchUnseen then RefreshTargetFrame() end
        RefreshNPCList()
        SyncMacros()
    end
    if #already > 0 then
        Print("|cffff6666Already listed:|r %s", table.concat(already, ", "))
    end
    return #added
end

-- One flow each for the slash commands and the config buttons.
local function RemoveWatched(name)
    local removed = RemoveNPC(name)
    if not removed then return false end
    -- Our macro, still to load, may hold it too: it mustn't come back (#110).
    if not macrosRestored then early.removed[Fold(name)] = true end
    ForgetNPC(name)
    RefreshNPCList()
    SyncMacros()
    Print("|cffff6666Removed:|r %s", removed)
    return true
end

local function ClearWatchList()
    ClearNPCs()
    if not macrosRestored then early.cleared = true end
    ResetDetections()
    RefreshNPCList()
    SyncMacros()
    Print("NPC list cleared.")
end

-- The beta's chat frame cannot be copied from, so exports go into a
-- selectable box: select one line, Ctrl+C, paste it into its own macro.
local exportFrame
local function ShowExport()
    local lines = ExportLines(StakeoutDB.npcList)
    if #lines == 0 then
        Print("The watch list is empty - nothing to export.")
        return
    end
    if not exportFrame then
        local f = CreateFrame("Frame", "StakeoutExportFrame", UIParent, "BackdropTemplate")
        exportFrame = f
        f:SetSize(460, 220)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        -- The config window opens it, in the same strata, and comes forward
        -- when its Export button is clicked: this one does too, and is raised
        -- over it each time it opens.
        f:SetToplevel(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        -- The title row ends where the text starts (34 px down).
        if not Theme.Window(f, { header = 22 }) then
            f:SetBackdrop({
                bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 14,
                insets = { left = 4, right = 4, top = 4, bottom = 4 },
            })
        end
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 14, -12)
        Theme.Accent(title)
        title:SetText("Stakeout watch list - one macro per line (each fits 255 characters)")
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 2, 2)
        local scroll = CreateFrame("ScrollFrame", "StakeoutExportScroll", f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 14, -34)
        scroll:SetPoint("BOTTOMRIGHT", -34, 14)
        Theme.Reading(f, scroll, 4)
        local eb = CreateFrame("EditBox", nil, scroll)
        eb:SetMultiLine(true)
        eb:SetAutoFocus(false)
        eb:SetFontObject("ChatFontNormal")
        eb:SetWidth(400)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() f:Hide() end)
        scroll:SetScrollChild(eb)
        f.eb = eb
        if UISpecialFrames then tinsert(UISpecialFrames, "StakeoutExportFrame") end
    end
    -- A macro holds 255 characters, so each line is its own macro; the blank
    -- lines make the boundaries obvious when selecting one.
    exportFrame.eb:SetText(table.concat(lines, "\n\n"))
    exportFrame:Show()
    exportFrame:Raise()
    exportFrame.eb:SetFocus()
    exportFrame.eb:HighlightText()
end

-------------------------------------------------------------------------------
-- CONFIG GUI (configFrame is declared with the layout switch, above)
-------------------------------------------------------------------------------
local MARKER_NAMES = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }
local MARKER_ICONS = {}
for i = 1, 8 do
    MARKER_ICONS[i] = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. i
end

local npcScrollRows = {}

-- The quest targets checkbox shows the setting, however it was last changed
-- (the window, or /stakeout quests while the window is open).
local function ShowQuestCheck()
    if configFrame and configFrame.questCheck then
        configFrame.questCheck:SetChecked(StakeoutDB.questTargets == true)
    end
    if configFrame and configFrame.huntCheck then
        configFrame.huntCheck:SetChecked(StakeoutDB.questHunt == true)
    end
end

-- Buttons for watched names not seen yet (#134): the checkbox and
-- /stakeout unseen. The list or the look of the buttons changes, so it goes
-- through the refresh, which waits for combat to end.
local function SetWatchUnseen(on)
    SetConfig("watchUnseen", on and true or false)
    if configFrame and configFrame.unseenCheck then configFrame.unseenCheck:SetChecked(StakeoutDB.watchUnseen) end
    RefreshTargetFrame()
end

function RefreshNPCList()
    if not configFrame or not configFrame.scrollContent then return end

    for _, row in ipairs(npcScrollRows) do row:Hide() end

    local parent = configFrame.scrollContent
    local yOff = 0

    for i, npcName in ipairs(StakeoutDB.npcList) do
        local row = npcScrollRows[i]
        if not row then
            row = CreateFrame("Frame", nil, parent)
            row:SetHeight(22)

            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetAllPoints(true)

            row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row.label:SetPoint("LEFT", row, "LEFT", 6, 0)
            row.label:SetJustifyH("LEFT")
            row.label:SetWidth(250)
            row.label:SetWordWrap(false)

            row.deleteBtn = CreateFrame("Button", nil, row, "UIPanelCloseButton")
            row.deleteBtn:SetSize(20, 20)
            row.deleteBtn:SetPoint("RIGHT", row, "RIGHT", -2, 0)
            row.deleteBtn:SetScript("OnClick", function()
                if row.npcName then RemoveWatched(row.npcName) end
            end)

            npcScrollRows[i] = row
        end

        row.npcName = npcName
        row.label:SetText(fmt("%d.  %s", i, npcName))
        row.bg:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.04 or 0.0)

        row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -yOff)
        row:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
        row:Show()
        yOff = yOff + 22
    end

    parent:SetHeight(math.max(yOff, 1))

    local count = #StakeoutDB.npcList
    if configFrame.countLabel then configFrame.countLabel:SetText(fmt("%d tracked", count)) end
    if configFrame.emptyTitle then
        configFrame.emptyTitle:SetShown(count == 0)
        configFrame.emptyHint:SetShown(count == 0)
    end
    if configFrame.macroCheck then configFrame.macroCheck:SetChecked(macroMode) end
    ShowQuestCheck()
end

-- Save a look (the config's dropdown, /stakeout look). The windows keep the
-- one they were built in until a /reload.
local function ChooseLook(look)
    SetConfig("theme", look)
    if Theme.Following() then
        Print("Look: %s, kept for when Stakeout doesn't follow Glass UI.", Theme.LABELS[look])
    elseif look == Theme.Active() then
        Print("Look: %s (the one in use).", Theme.LABELS[look])
    else
        Print("Look: %s. Type |cff00ff00/reload|r to apply it.", Theme.LABELS[look])
    end
end

-- The config window (#34): the watch list on the left, the settings on the
-- right. Each column is laid out down a y cursor, in px from the window's top.
-- 574: the Layout row (#88) took 34 px; 586: Skip dead mobs (#95) took 30, the
-- Button icon label moving onto its picker's row gave back 18; 488: Layout,
-- Button icon and Scale moved to the Customize panel (#98), the button that
-- opens it in their place (98 px back). With Glass UI and the quests: 668.
local CFG_W, CFG_H = 712, 488
local QUEST_H = 136               -- the quest targets section, with Quests.lua loaded (two checkboxes)
local COL_W = 324
local LEFT, RIGHT = 16, 372   -- the columns' left edges
local TOP = -50               -- where both columns start, under the title row
local CHECK = 26              -- a checkbox's size; its art is about two thirds of it (FOREVER-PROBE.md §13)

local function Rule(parent, x, y, width)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    t:SetSize(width, 1)
    t:SetColorTexture(0.4, 0.4, 0.4, 0.5)
    return t
end

local function SectionTitle(parent, x, y, text)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    fs:SetText(text)
    Theme.Accent(fs)
    return fs
end

-- A row's label, its left edge at x and its middle at y.
local function RowLabel(parent, x, y, text)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", parent, "TOPLEFT", x, y)
    fs:SetText(text)
    return fs
end

-- A checkbox with its label in white and, optionally, a line under the label
-- in grey. Takes 30 px down, or 44 with the line. The line is one line, as
-- wide as the column leaves it: a longer one ends in "...", never past the
-- window's edge (the hunt line did, on the owner's screen).
local function Check(parent, x, y, label, desc)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(CHECK, CHECK)
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    local text = cb.text or cb.Text
    if text then
        text:SetFontObject("GameFontHighlight")
        text:SetText(label)
    end
    if desc then
        cb.desc = parent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        if text then
            cb.desc:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -3)
        else
            cb.desc:SetPoint("TOPLEFT", cb, "BOTTOMRIGHT", 2, 2)
        end
        cb.desc:SetWidth(COL_W - CHECK)
        cb.desc:SetJustifyH("LEFT")
        cb.desc:SetWordWrap(false)
        cb.desc:SetText(desc)
    end
    return cb
end

-- Helper: create a labeled checkbox bound to a setting
local function MakeCheckbox(parent, x, y, label, dbKey, onChange, desc)
    local cb = Check(parent, x, y, label, desc)
    cb:SetChecked(StakeoutDB[dbKey])
    cb:SetScript("OnClick", function(self)
        SetConfig(dbKey, self:GetChecked() and true or false)
        if onChange then onChange(StakeoutDB[dbKey]) end
    end)
    return cb
end

-- A row of picture buttons, the chosen one lit. entries: { texture, name }.
local function MakePicker(parent, x, y, entries, chosen, onPick)
    local buttons = {}
    for idx, entry in ipairs(entries) do
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(26, 26)
        b:SetPoint("TOPLEFT", parent, "TOPLEFT", x + (idx - 1) * 30, y)

        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints(true)
        b.icon:SetTexture(entry.texture)

        b.selected = b:CreateTexture(nil, "OVERLAY")
        b.selected:SetPoint("TOPLEFT", -2, 2)
        b.selected:SetPoint("BOTTOMRIGHT", 2, -2)
        b.selected:SetColorTexture(1, 1, 1, 0.25)
        b.selected:Hide()

        b.ht = b:CreateTexture(nil, "HIGHLIGHT")
        b.ht:SetAllPoints(true)
        b.ht:SetColorTexture(1, 1, 1, 0.15)

        b:SetScript("OnClick", function()
            for _, other in ipairs(buttons) do other.selected:Hide() end
            b.selected:Show()
            onPick(idx, entry)
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(entry.name, 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)

        if chosen == idx then b.selected:Show() end
        buttons[idx] = b
    end
    return buttons
end

local function MakeBackdrop(frame, edgeSize, insets, bg, border)
    frame:SetBackdrop({
        bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = edgeSize,
        insets = insets,
    })
    frame:SetBackdropColor(unpack(bg))
    frame:SetBackdropBorderColor(unpack(border))
end

-- The Layout, Button icon and Scale rows (#88, #95, #98), on the Customize
-- panel since #98. cfg: the config window, which keeps the references the
-- rest of the file and the tests use (layoutDropdown, iconLabel, iconPicker).
-- Each change calls onChange (the preview's redraw). Returns the y under them.
function L.BuildFrameControls(parent, cfg, x, y, onChange)
    onChange = onChange or function() end
    -- Layout (#88): the same switch as /stakeout layout.
    RowLabel(parent, x + 4, y - 14, "Layout")
    local layoutDropdown = CreateFrame("Frame", "StakeoutLayoutDropdown", parent, "UIDropDownMenuTemplate")
    layoutDropdown:SetPoint("LEFT", parent, "TOPLEFT", x + 52, y - 14)
    UIDropDownMenu_SetWidth(layoutDropdown, 160)
    UIDropDownMenu_Initialize(layoutDropdown, function()
        for _, layout in ipairs(LAYOUTS) do
            local info   = UIDropDownMenu_CreateInfo()
            info.text    = LAYOUT_LABELS[layout]
            info.value   = layout
            info.checked = (CurrentLayout() == layout)
            info.func = function() SetLayout(layout) end
            UIDropDownMenu_AddButton(info)
        end
    end)
    cfg.layoutDropdown = layoutDropdown

    -- The label on the picker's row, as "Marker" is; the picker past it.
    y = y - 34
    cfg.iconLabel = RowLabel(parent, x + 4, y - 13, "Button icon")
    cfg.iconPicker = MakePicker(parent, x + 80, y, BUTTON_ICONS, StakeoutDB.buttonIcon or 1, function(idx, entry)
        SetConfig("buttonIcon", idx)
        RefreshTargetFrame()
        onChange()
        Print("Button icon set to: %s", entry.name)
    end)

    -- Scale: the label, its value at the column's right, the slider under them.
    y = y - 38
    local scaleLabel = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    scaleLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 4, y)
    scaleLabel:SetText("Scale")
    local scaleValue = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    scaleValue:SetPoint("TOPRIGHT", parent, "TOPLEFT", x + COL_W - 4, y)

    y = y - 20
    local slider = CreateFrame("Slider", "StakeoutScaleSlider", parent, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 60, y)
    slider:SetWidth(COL_W - 68)
    slider:SetMinMaxValues(50, 300)
    slider:SetValueStep(10)
    slider:SetObeyStepOnDrag(true)
    slider:SetValue((StakeoutDB.frameScale or 1.0) * 100)

    slider.Low  = slider.Low  or _G[slider:GetName() .. "Low"]
    slider.High = slider.High or _G[slider:GetName() .. "High"]
    slider.Text = slider.Text or _G[slider:GetName() .. "Text"]
    if slider.Low  then slider.Low:SetText("0.5x")  end
    if slider.High then slider.High:SetText("3.0x") end
    if slider.Text then slider.Text:SetText("")      end

    local function UpdateScaleLabel(val)
        scaleValue:SetText(fmt("%.0f%%", val))
    end
    UpdateScaleLabel(slider:GetValue())

    slider:SetScript("OnValueChanged", function(_, val)
        val = math.floor(val / 10 + 0.5) * 10
        SetConfig("frameScale", val / 100)
        -- The target frame is protected; rescale it once combat ends.
        FitScale()
        UpdateScaleLabel(val)
        onChange()
    end)
    return y - 26
end

local function CreateConfigFrame()
    if configFrame then
        configFrame:SetShown(not configFrame:IsShown())
        if configFrame:IsShown() then RefreshNPCList() end
        return
    end

    local f = CreateFrame("Frame", "StakeoutConfigFrame", UIParent, "BackdropTemplate")
    configFrame = f

    -- The Glass UI switch only means something with Glass UI loaded.
    local suiteRow = Theme.SuiteAvailable()
    -- Quests.lua owns quest targets; without it there's nothing to switch.
    local quests = ns.quests and ns.quests.SetEnabled and ns.quests
    local height = CFG_H + (suiteRow and 44 or 0) + (quests and QUEST_H or 0)
    f:SetSize(CFG_W, height)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    -- The title row ends at the rule under it (40 px down).
    if not Theme.Window(f, { header = 40 }) then
        MakeBackdrop(f, 16, { left = 4, right = 4, top = 4, bottom = 4 },
            { 0.08, 0.08, 0.10, 0.95 }, { 0.4, 0.4, 0.4, 1 })
    end

    f:SetScript("OnMouseDown", function(self, btn)
        if btn == "LeftButton" then self:StartMoving() end
    end)
    f:SetScript("OnMouseUp", function(self)
        self:StopMovingOrSizing()
        -- The Customize panel follows where the window went (#98).
        if ns.customize then ns.customize.Place() end
    end)

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    title:SetPoint("TOP", f, "TOP", 0, -12)
    title:SetText("|cff33ccffStakeout|r")

    Rule(f, 14, -40, CFG_W - 28)
    -- Between the columns, from under the title row to the bottom.
    local split = f:CreateTexture(nil, "ARTWORK")
    split:SetPoint("TOPLEFT", f, "TOPLEFT", RIGHT - 16, TOP)
    split:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", RIGHT - 16, 16)
    split:SetWidth(1)
    split:SetColorTexture(0.4, 0.4, 0.4, 0.5)

    ---------------------------------------------------------------------------
    -- Left: the watch list
    ---------------------------------------------------------------------------
    local y = TOP
    SectionTitle(f, LEFT, y, "Watch list")

    f.countLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.countLabel:SetPoint("TOPRIGHT", f, "TOPLEFT", LEFT + COL_W, y - 4)

    y = y - 28
    local addBox = CreateFrame("EditBox", "StakeoutAddBox", f, "BackdropTemplate")
    addBox:SetPoint("TOPLEFT", f, "TOPLEFT", LEFT, y)
    addBox:SetSize(COL_W - 98, 26)
    addBox:SetFontObject("ChatFontNormal")
    addBox:SetAutoFocus(false)
    addBox:SetMaxLetters(255)
    if not Theme.Control(addBox) then
        MakeBackdrop(addBox, 12, { left = 4, right = 4, top = 2, bottom = 2 },
            { 0.1, 0.1, 0.12, 0.9 }, { 0.5, 0.5, 0.5, 0.8 })
    end
    addBox:SetTextInsets(6, 6, 0, 0)

    addBox.placeholder = addBox:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    addBox.placeholder:SetPoint("LEFT", addBox, "LEFT", 8, 0)
    addBox.placeholder:SetText("Exact NPC name (several: A; B; C)")
    addBox:SetScript("OnEditFocusGained", function(self) self.placeholder:Hide() end)
    addBox:SetScript("OnEditFocusLost", function(self)
        if self:GetText() == "" then self.placeholder:Show() end
    end)
    addBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    local addBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    addBtn:SetPoint("LEFT", addBox, "RIGHT", 8, 0)
    addBtn:SetSize(90, 26)
    addBtn:SetText("Add NPC")

    local function DoAddNPC()
        if AddNames(addBox:GetText()) > 0 then
            addBox:SetText("")
            addBox:ClearFocus()
        end
    end
    addBtn:SetScript("OnClick", DoAddNPC)
    addBox:SetScript("OnEnterPressed", DoAddNPC)

    y = y - 32
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", f, "TOPLEFT", LEFT + 2, y)
    hint:SetText("Separate multiple names with semicolons.")

    -- From the bottom up: the macro checkbox and its line, the unseen one
    -- (#134) and its line, then the buttons.
    local macroY = -(height - 16 - 40)
    local unseenY = macroY + 44
    local buttonsY = unseenY + 36

    -- The list fills the space between the hint and the buttons.
    y = y - 18
    local scrollParent = CreateFrame("Frame", nil, f, "BackdropTemplate")
    scrollParent:SetPoint("TOPLEFT", f, "TOPLEFT", LEFT, y)
    scrollParent:SetSize(COL_W, y - buttonsY - 10)
    if not Theme.Reading(scrollParent) then
        MakeBackdrop(scrollParent, 12, { left = 2, right = 2, top = 2, bottom = 2 },
            { 0.04, 0.04, 0.06, 0.8 }, { 0.3, 0.3, 0.3, 0.8 })
    end

    local scrollFrame = CreateFrame("ScrollFrame", "StakeoutScrollFrame",
        scrollParent, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", scrollParent, "TOPLEFT", 4, -4)
    scrollFrame:SetPoint("BOTTOMRIGHT", scrollParent, "BOTTOMRIGHT", -24, 4)

    local scrollContent = CreateFrame("Frame", nil, scrollFrame)
    scrollContent:SetSize(COL_W - 28, 1)
    scrollFrame:SetScrollChild(scrollContent)
    f.scrollContent = scrollContent

    -- Shown while the list is empty (RefreshNPCList).
    f.emptyTitle = scrollParent:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    f.emptyTitle:SetPoint("CENTER", scrollParent, "CENTER", 0, 10)
    f.emptyTitle:SetText("No NPCs tracked")
    f.emptyHint = scrollParent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.emptyHint:SetPoint("TOP", f.emptyTitle, "BOTTOM", 0, -6)
    f.emptyHint:SetText("Add an exact NPC name above to start watching.")

    -- Reset detections / Export / Clear list, the column's width together.
    local resetBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    resetBtn:SetPoint("TOPLEFT", f, "TOPLEFT", LEFT, buttonsY)
    resetBtn:SetSize(130, 26)
    resetBtn:SetText("Reset detections")
    resetBtn:SetScript("OnClick", function()
        ResetDetections()
        Print("Detections reset.")
    end)

    local exportBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    exportBtn:SetPoint("LEFT", resetBtn, "RIGHT", 6, 0)
    exportBtn:SetSize(90, 26)
    exportBtn:SetText("Export")
    exportBtn:SetScript("OnClick", ShowExport)

    local clearBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    clearBtn:SetPoint("LEFT", exportBtn, "RIGHT", 6, 0)
    clearBtn:SetSize(COL_W - 130 - 90 - 12, 26)
    clearBtn:SetText("Clear list")
    clearBtn:SetScript("OnClick", function()
        StaticPopupDialogs["STAKEOUT_CLEAR_CONFIRM"] = {
            text = "Remove all NPCs from the watch list?",
            button1 = "Yes",
            button2 = "No",
            OnAccept = ClearWatchList,
            timeout = 0, whileDead = true, hideOnEscape = true,
        }
        StaticPopup_Show("STAKEOUT_CLEAR_CONFIRM")
    end)

    local unseenCheck = Check(f, LEFT, unseenY, "Show watched NPCs before they're seen",
        "A button for each, to click and check if it's up.")
    unseenCheck:SetChecked(StakeoutDB.watchUnseen == true)
    unseenCheck:SetScript("OnClick", function(self) SetWatchUnseen(self:GetChecked()) end)
    f.unseenCheck = unseenCheck

    -- Not a StakeoutDB setting: the macro's existence is the setting.
    local macroCheck = Check(f, LEFT, macroY, "Save list in a character macro",
        "Restores the list when you log in.")
    macroCheck:SetScript("OnClick", function(self)
        self:SetChecked(SetMacroMode(self:GetChecked() and true or false))
    end)
    f.macroCheck = macroCheck

    ---------------------------------------------------------------------------
    -- Right: the settings
    ---------------------------------------------------------------------------
    local x = RIGHT
    y = TOP
    SectionTitle(f, x, y, "Alerts")

    y = y - 26
    MakeCheckbox(f, x, y, "Flash taskbar on detection", "flashOnFind")
    y = y - 30
    MakeCheckbox(f, x, y, "Play sound on detection", "soundOnFind")

    y = y - 32
    RowLabel(f, x + 4, y - 14, "Sound")
    local soundDropdown = CreateFrame("Frame", "StakeoutSoundDropdown", f, "UIDropDownMenuTemplate")
    soundDropdown:SetPoint("LEFT", f, "TOPLEFT", x + 44, y - 14)
    UIDropDownMenu_SetWidth(soundDropdown, 220)

    UIDropDownMenu_Initialize(soundDropdown, function()
        local current = StakeoutDB.soundChoice or "Raid Warning"
        for _, entry in ipairs(GetAlertSounds()) do
            local entryName = entry.name
            local info      = UIDropDownMenu_CreateInfo()
            info.text    = entryName
            info.value   = entryName
            info.checked = (current == entryName)
            info.func = function()
                UIDropDownMenu_SetText(soundDropdown, entryName)
                SetConfig("soundChoice", entryName)
                -- Preview with the runtime logic, so the answer is honest.
                if not SafePlaySound(entry) then
                    Print("|cffff6666Couldn't play '%s' on this client.|r Falling back to Raid Warning.", entryName)
                    SafePlaySound(ALERT_SOUNDS_BASE[1])
                else
                    Print("Alert sound set to: %s", entryName)
                end
            end
            UIDropDownMenu_AddButton(info)
        end
    end)
    UIDropDownMenu_SetText(soundDropdown, StakeoutDB.soundChoice or "Raid Warning")

    y = y - 40
    Rule(f, x, y, COL_W)
    y = y - 12
    SectionTitle(f, x, y, "Raid marking")

    y = y - 26
    MakeCheckbox(f, x, y, "Mark the target when you click", "enableMarking",
        function() RefreshTargetFrame() end, "Left-click marks; right-click only targets.")

    y = y - 44
    RowLabel(f, x + 4, y - 13, "Marker")
    local markers = {}
    for i = 1, 8 do markers[i] = { texture = MARKER_ICONS[i], name = MARKER_NAMES[i] } end
    MakePicker(f, x + 60, y, markers, StakeoutDB.markerIndex, function(idx)
        SetConfig("markerIndex", idx)
        RefreshTargetFrame()
        Print("Marker set to: %s", MARKER_NAMES[idx])
    end)

    y = y - 36
    Rule(f, x, y, COL_W)
    y = y - 12
    SectionTitle(f, x, y, "Target frame")

    y = y - 26
    MakeCheckbox(f, x, y, "Lock frame position", "lockFrame", nil, "Alt + drag overrides the lock.")

    -- #95: off by default, so a click with only corpses in reach targets one
    -- (unmarked) and the player sees they're in the right place. The macros
    -- change, so the buttons are rewritten out of combat (after it, in one).
    -- No grey line under it (the window has no room left): its tooltip says.
    y = y - 44
    local skipDead = MakeCheckbox(f, x, y, "Skip dead mobs", "skipDead", function() RefreshTargetFrame() end)
    skipDead:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Skip dead mobs", 1, 1, 1)
        GameTooltip:AddLine("Skip corpses when no live mob is in reach.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    skipDead:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.skipDeadCheck = skipDead

    -- #98: the layout, the icon, the scale and what the buttons show live in
    -- the Customize panel beside this window, with a preview (Customize.lua).
    y = y - 30
    local customize = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    customize:SetSize(180, 22)
    customize:SetPoint("TOPLEFT", f, "TOPLEFT", x + 4, y - 3)
    customize:SetText("Customize buttons...")
    customize:SetScript("OnClick", function()
        if ns.customize then ns.customize.Toggle() end
    end)
    f.customizeButton = customize

    -- Look: every window's, built in when it is made, so a choice applies
    -- after a /reload. The note says so while the choice isn't the one worn.
    y = y - 34
    RowLabel(f, x + 4, y - 14, "Look")
    local lookDropdown = CreateFrame("Frame", "StakeoutLookDropdown", f, "UIDropDownMenuTemplate")
    lookDropdown:SetPoint("LEFT", f, "TOPLEFT", x + 44, y - 14)
    UIDropDownMenu_SetWidth(lookDropdown, 120)

    local lookNote = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    lookNote:SetPoint("LEFT", lookDropdown, "RIGHT", -6, 2)

    local function ShowLook()
        local chosen = StoredLook()
        UIDropDownMenu_SetText(lookDropdown, Theme.LABELS[chosen])
        if Theme.Following() then
            lookNote:SetText("Glass UI's in use")
        else
            lookNote:SetText(chosen ~= Theme.Active() and "/reload to apply" or "")
        end
    end

    UIDropDownMenu_Initialize(lookDropdown, function()
        for _, look in ipairs(Theme.LOOKS) do
            local info   = UIDropDownMenu_CreateInfo()
            info.text    = Theme.LABELS[look]
            info.value   = look
            info.checked = (StoredLook() == look)
            info.func = function()
                ChooseLook(look)
                ShowLook()
            end
            UIDropDownMenu_AddButton(info)
        end
    end)
    ShowLook()

    if suiteRow then
        y = y - 34
        local follow = MakeCheckbox(f, x, y, "Use Glass UI appearance", "followGlassUI", function(on)
            Print("%s Glass UI's look after a |cff00ff00/reload|r.", on and "Stakeout will wear" or "Stakeout won't wear")
        end, "Its glass, tint and accent; off, the look above.")
        f.followCheck = follow
    end

    -- Quest targets (#24, #61): experimental and off by default. The same
    -- switch as /stakeout quests, which says what it covers today.
    if quests then
        y = y - (suiteRow and 50 or 40)
        Rule(f, x, y, COL_W)
        y = y - 12
        SectionTitle(f, x, y, "Quest targets")
        y = y - 26
        local questCheck = Check(f, x, y, "Show buttons for quest mobs",
            "Experimental. With Questie: droppers and turn-ins too.")
        questCheck:SetScript("OnClick", function(self)
            quests.SetEnabled(self:GetChecked() and true or false)
            ShowQuestCheck()
            quests.PrintState()
        end)
        f.questCheck = questCheck
        -- Hunt mode (#81): the same switch as /stakeout quests hunt.
        y = y - 44
        local huntCheck = Check(f, x, y, "Show quest mobs before they're seen",
            "Needs Questie. Spawns within 80 yd, nearest first.")
        huntCheck:SetScript("OnClick", function(self)
            quests.SetHunt(self:GetChecked() and true or false)
            ShowQuestCheck()
            quests.PrintState()
        end)
        f.huntCheck = huntCheck
    end

    -- ESC closes config
    if UISpecialFrames then tinsert(UISpecialFrames, "StakeoutConfigFrame") end

    -- The Customize panel (#98), built now, hidden: its controls exist with
    -- the window (configFrame.layoutDropdown, the scale slider, the picker).
    if ns.customize then
        ns.customize.Build(f, {
            RowLabel = RowLabel, MakeCheckbox = MakeCheckbox, SectionTitle = SectionTitle, Rule = Rule,
            COL_W = COL_W, CHECK = CHECK, RefreshTargetFrame = RefreshTargetFrame,
            StyleWindow = function(frame, opts)
                if not Theme.Window(frame, opts) then
                    MakeBackdrop(frame, 16, { left = 4, right = 4, top = 4, bottom = 4 },
                        { 0.08, 0.08, 0.10, 0.95 }, { 0.4, 0.4, 0.4, 1 })
                end
            end,
        })
        ShowLayoutChoice()
    end

    RefreshNPCList()
    f:Show()
end

-------------------------------------------------------------------------------
-- Event frame
-------------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")

-- Character macros can load after PLAYER_LOGIN. The client has loaded them
-- once it reports any (a player with none at all gets the timer fallback).
local function MacrosLoaded()
    local ok, account, character = pcall(GetNumMacros)
    return ok and ((tonumber(account) or 0) + (tonumber(character) or 0)) > 0
end

-- Said once, and only once the macros are known: before that, a macro that
-- is about to load would be reported missing, and `/stakeout macro on` typed
-- in answer would race it. No saved settings is a character's first login as
-- much as a file that didn't load, and nothing here tells the two apart
-- (#118): the notice says what is so, blames nothing, and offers the backup.
-- Not after a macro backup was found, even with a `macro off` queued that
-- doesn't adopt it (its names were merged), and with no claim that the list
-- is empty: names may have been added since login (Codex on #130).
local settingsNoticeShown = false
local function ShowSettingsNotice()
    if settingsNoticeShown then return end
    settingsNoticeShown = true
    if settingsLoaded or macroMode or macrosRestored then return end
    Print("|cffffcc00No saved settings for this character, so Stakeout started from its defaults.|r " ..
        "Type |cff00ff00/stakeout macro on|r to also keep your watch list in a character macro, which " ..
        "brings it back at every login.")
end

-- The macros are loaded (or, for a player with none, 15 s have passed): adopt
-- ours if it is there, say the settings notice if it still applies, and
-- carry out a `macro on` or `off` that had to wait. Called again for a macro
-- of ours found after the 15 s fallback, when a `macro off` must still delete it.
local function OnMacrosKnown()
    if not macrosKnown then
        macrosKnown = true
        if not macrosRestored then RestoreFromMacros() end
        ShowSettingsNotice()
    end
    ApplyPendingMacroMode()
end

local function OnLogin()
    RestoreFromMacros()
    Print("Loaded. |cff00ff00/stakeout|r to open config. Tracking %d NPCs.", #StakeoutDB.npcList)
    if macrosRestored or MacrosLoaded() then
        OnMacrosKnown()
    else
        C_Timer.After(15, OnMacrosKnown)
    end
end

local function OnCombatEnd()
    if targetFrame then
        if targetFrame.stopPending then
            targetFrame.stopPending = nil
            targetFrame.isMoving = nil
            targetFrame:StopMovingOrSizing()
            SaveFramePosition(targetFrame)
        end
        FitScale()
    end
    if macroSyncPending then SyncMacros() end
    ApplyPendingMacroMode()
    RefreshTargetFrame()
end

-- PLAYER_REGEN_DISABLED arrives before lockdown: the last moment a drag on the
-- protected frame can still be stopped, instead of following the cursor for
-- the whole fight.
local function OnCombatStart()
    if targetFrame and targetFrame.isMoving and not InCombatLockdown() then
        targetFrame.isMoving = nil
        targetFrame:StopMovingOrSizing()
        SaveFramePosition(targetFrame)
    end
end

-- UNIT_NAME_UPDATE: a creature not yet in the client's cache shows up as
-- "Unknown" and gets its real name a moment later.
local function NameUpdated(unit)
    if IsSecret(unit) or type(unit) ~= "string" then return end
    if unit:match("^nameplate%d+$") then
        CheckUnit(unit, true)
    elseif unit == "target" or unit == "mouseover" then
        CheckUnit(unit, false)
    end
end

eventFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... ~= addonName then return end
        self:UnregisterEvent("ADDON_LOADED")

        EnsureDefaults()
        -- The look is fixed for the session before the first window is made.
        local _, why = Theme.Init(StoredLook(), StakeoutDB.followGlassUI ~= false, function()
            if not (configFrame and configFrame:IsShown()) then CreateConfigFrame() end
        end)
        if why then Print("The glass look isn't available (%s); using the WoW Forever look.", why) end
        CreateTargetFrame()

        RegisterEvents(self, "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED",
            "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED",
            "UPDATE_MOUSEOVER_UNIT", "UNIT_NAME_UPDATE", "UNIT_DIED", "UPDATE_MACROS",
            "SPELLS_CHANGED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED")
        C_Timer.NewTicker(1, Tick)

        Rescan()
        if StakeoutDB.watchUnseen then RefreshTargetFrame() end

    elseif event == "PLAYER_LOGIN" then
        OnLogin()

    elseif event == "UPDATE_MACROS" then
        -- Macros may load after PLAYER_LOGIN, and an early update can arrive
        -- before they have: keep trying until our macro is found. After that
        -- this event only echoes our own writes, and a restore then could
        -- bring back a name removed in combat (its write still pending).
        if not macrosRestored then RestoreFromMacros() end
        -- Done once our macro was found, or once the macros are loaded without
        -- one (turning the mode on later adopts or creates it directly).
        if macrosRestored or MacrosLoaded() then
            self:UnregisterEvent("UPDATE_MACROS")
            OnMacrosKnown()
        end

    elseif event == "NAME_PLATE_UNIT_ADDED" then
        CheckUnit(..., true)

    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        PlateRemoved(...)

    elseif event == "PLAYER_TARGET_CHANGED" then
        CheckUnit("target", false)
        UpdateTargetRing()

    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        -- A smaller screen may no longer hold the frame (in combat, its end does).
        FitScale()
        -- ...nor the Customize panel where it was (#98; a plain frame).
        if ns.customize then ns.customize.Place() end

    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        CheckUnit("mouseover", false)

    elseif event == "UNIT_DIED" then
        UnitDied(...)
        -- A target that dies mid-fight changes no target (Codex on the plan).
        UpdateTargetRing()

    elseif event == "UNIT_NAME_UPDATE" then
        NameUpdated(...)
        -- The target's real name, a moment after "Unknown".
        local unit = ...
        if not IsSecret(unit) and unit == "target" then UpdateTargetRing() end

    elseif event == "SPELLS_CHANGED" then
        ns.range.Invalidate()

    elseif event == "PLAYER_REGEN_DISABLED" then
        OnCombatStart()

    elseif event == "PLAYER_REGEN_ENABLED" then
        OnCombatEnd()
    end
end)
RegisterEvents(eventFrame, "ADDON_LOADED")

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------
SLASH_STAKEOUT1 = "/stakeout"
SLASH_STAKEOUT2 = "/stake"

SlashCmdList["STAKEOUT"] = function(input)
    input = (input or ""):trim()
    local cmd, rest = input:match("^(%S+)%s*(.*)")
    cmd  = cmd  and cmd:lower() or ""
    rest = rest and rest:trim() or ""

    if cmd == "config" or cmd == "options" or cmd == "settings" or cmd == "" then
        CreateConfigFrame()

    elseif cmd == "add" and rest ~= "" then
        AddNames(rest)

    elseif cmd == "remove" or cmd == "del" then
        if rest == "" then Print("Usage: /stakeout remove <NPC Name>") return end
        if not RemoveWatched(rest) then Print("'%s' not found in list.", rest) end

    elseif cmd == "list" then
        if #StakeoutDB.npcList == 0 then
            Print("NPC list is empty. Use |cff00ff00/stakeout add <name>|r or open config.")
        else
            Print("Tracked NPCs (%d):", #StakeoutDB.npcList)
            for i, npc in ipairs(StakeoutDB.npcList) do
                Print("  %d. %s", i, npc)
            end
        end

    elseif cmd == "macro" then
        local arg = rest:lower()
        if arg == "on" then
            SetMacroMode(true)
        elseif arg == "off" then
            SetMacroMode(false)
        else
            Print("Keeping the list in a character macro: %s. Use |cff00ff00/stakeout macro on|r or |cff00ff00off|r.",
                macroMode and "|cff00ff00on|r" or "|cffff6666off|r")
        end

    elseif cmd == "export" then
        ShowExport()

    elseif cmd == "look" then
        local arg = rest:lower()
        if Theme.IsLook(arg) then
            ChooseLook(arg)
        else
            Print("Look: %s. Use |cff00ff00/stakeout look forever|r or |cff00ff00glass|r (applies after a /reload).",
                Theme.Following() and "Glass UI's" or Theme.LABELS[Theme.Active()])
        end

    elseif cmd == "layout" then
        local arg = rest:lower()
        if arg ~= "" and SetLayout(arg) then
            Print("Layout: %s.%s", LAYOUT_LABELS[arg],
                InCombatLockdown() and " It applies when combat ends." or "")
        else
            Print("Layout: %s. Use |cff00ff00/stakeout layout icons|r, |cff00ff00list|r or |cff00ff00list2|r.",
                LAYOUT_LABELS[CurrentLayout()])
        end

    elseif cmd == "unseen" then
        local arg = rest:lower()
        if arg == "on" or arg == "off" then SetWatchUnseen(arg == "on") end
        Print("Buttons for watched NPCs not seen yet: %s.%s", StakeoutDB.watchUnseen and "on" or "off",
            pendingRefresh and " The buttons change when combat ends." or
            " Use |cff00ff00/stakeout unseen on|r or |cff00ff00off|r.")

    elseif cmd == "quests" then
        -- Quests.lua owns the feature; the core only passes the command on.
        local quests = ns.quests
        if not (quests and quests.SetEnabled) then
            Print("Quest targets aren't loaded.")
            return
        end
        local arg = rest:lower()
        local hunt = arg:match("^hunt%s+(%a+)$")
        if arg == "on" or arg == "off" then
            quests.SetEnabled(arg == "on")
            ShowQuestCheck()
        elseif hunt == "on" or hunt == "off" then
            quests.SetHunt(hunt == "on")
            ShowQuestCheck()
        end
        quests.PrintState()

    elseif cmd == "clear" then
        ClearWatchList()

    elseif cmd == "reset" then
        ResetDetections()
        Print("Detections reset. Rescanning...")

    else
        Print("|cff33ccff--- Stakeout ---|r")
        Print("  /stakeout                     — Open config panel")
        Print("  /stakeout add <Name>; <Name>  — Add one or more NPCs")
        Print("  /stakeout remove <Name>       — Remove an NPC")
        Print("  /stakeout list                — List tracked NPCs in chat")
        Print("  /stakeout export              — Copy the list as /stakeout add lines")
        Print("  /stakeout macro on / off      — Keep the list in a character macro")
        Print("  /stakeout look forever/glass  — The windows' look (after a /reload)")
        Print("  /stakeout layout icons/list/list2 — The target frame: icons, or rows with whole names")
        Print("  /stakeout unseen on / off     — A button for each watched NPC, seen or not")
        Print("  /stakeout quests on / off     — Quest target buttons (experimental)")
        Print("  /stakeout quests hunt on / off — ...and quest mobs before they're seen")
        Print("  /stakeout clear               — Remove all NPCs")
        Print("  /stakeout reset               — Clear detections & rescan")
    end
end

-------------------------------------------------------------------------------
-- What Quests.lua uses from the core. It loads after this file and shares the
-- addon's namespace; the core looks ns.quests up only when it needs it.
-------------------------------------------------------------------------------
ns.core = {
    Print = Print, IsSecret = IsSecret, ReadNPC = ReadNPC, RegisterEvents = RegisterEvents,
    SetConfig = SetConfig, RequestFrameRefresh = RefreshTargetFrame, CacheFace = CacheFace, Rescan = Rescan,
    MacroSafeName = MacroSafeName, NAME_MAX = NAME_MAX, IsWatchDisplayed = IsWatchDisplayed,
    IsRefreshPending = function() return pendingRefresh end,
    SetQuestMute = SetQuestMute, PruneQuestMutes = PruneQuestMutes, LINGER = LINGER,
    Announce = Announce, REARM = REARM, RefreshAlertMarks = RefreshAlertMarks,
    -- Whether the watch list's current detection already alerted for this
    -- unit (Sighted's alertedGuids): one NPC targeted, then plated, alerts once.
    WatchAlerted = function(guid)
        if IsSecret(guid) or guid == nil then return false end
        for _, entry in pairs(detected) do
            if entry.alertedGuids and entry.alertedGuids[guid] then return true end
        end
        return false
    end,
    BUTTON_ICONS = BUTTON_ICONS, MARKER_ICONS = MARKER_ICONS, MARKER_NAMES = MARKER_NAMES,
}

-------------------------------------------------------------------------------
-- Test seam (tests/). Harmless in game.
-------------------------------------------------------------------------------
Stakeout._test = {
    detected = detected, announced = announced, eventFailures = eventFailures,
    ReadNPC = ReadNPC, CheckUnit = CheckUnit, PlateRemoved = PlateRemoved,
    UnitDied = UnitDied, Sweep = Sweep, ParseNames = ParseNames, ExportLines = ExportLines,
    AddNames = AddNames, RefreshTargetFrame = RefreshTargetFrame, OnCombatEnd = OnCombatEnd,
    REARM = REARM, quietGuids = quietGuids,
    NAME_MAX = NAME_MAX, MACRO_NAMES = MACRO_NAMES, MACRO_EMPTY = MACRO_EMPTY, MACRO_MARK = MACRO_MARK, SetMacroMode = SetMacroMode,
    macroMode = function() return macroMode end,
    CreateConfigFrame = CreateConfigFrame, ShowExport = ShowExport,
    RegisterEvents = RegisterEvents,
    buttons = targetButtons, frame = function() return targetFrame end,
    settingsLoaded = function() return settingsLoaded end,
    LINGER = LINGER,
    Tick = Tick, MacroSafeName = MacroSafeName, ResetDetections = ResetDetections,
    lastApplied = function() return lastApplied end,
    portraitCount = function() return portraitCount end, FitScale = FitScale, PORTRAIT_MAX = PORTRAIT_MAX, CacheFace = CacheFace,
    pendingRefresh = function() return pendingRefresh end,
    look = function() return Theme.Active() end,
    ROW_W_MIN = ROW_W_MIN, ROW_W_MAX = ROW_W_MAX, ROW_H = ROW_H, UpdateTargetRing = UpdateTargetRing,
    appliedWidth = function() return appliedWidth end,
    appliedLayout = function() return appliedLayout end,
    announcedAt = function(name) return announceTimes[name] end,
    -- Range.lua's brackets, for StakeoutProbe's `tagged` (#95): read-only.
    range = ns.range,
}
