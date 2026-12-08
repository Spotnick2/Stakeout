-- StakeoutProbe: #115, the quest log's collapsed headers on Forever: whether
-- a quest under a collapsed header is missing from GetInfo's rows (as on
-- Retail), and whether a read with every collapsed header opened and closed
-- again would work (as Blizzard's own quest search does): that
-- ExpandQuestHeader shows the quests under it at once, that collapsing the
-- same headers from the last row up restores the player's state, what
-- QUEST_LOG_UPDATE it sends, and whether combat refuses it. Measured on 71309
-- (FOREVER-PROBE.md §12 `headers`): nothing is hidden, so Stakeout opens no
-- header. It touches only the quest log's headers, and puts them back.
--
-- Procedure: /fp steps so headers.

local _, NS = ...
local Probe = NS.Probe
local function G(name) return rawget(_G, name) end
local function say(msg) Probe:Say(msg) end
local function secret(v)
    local fn = G("issecretvalue")
    return fn ~= nil and fn(v) == true
end
local function call(fn, ...)
    if type(fn) ~= "function" then return false, "MISSING" end
    return pcall(fn, ...)
end
local function QL(fn, ...)
    local t = G("C_QuestLog")
    return call(type(t) == "table" and t[fn] or nil, ...)
end
local function now()
    local ok, t = call(G("GetTime"))
    return ok and type(t) == "number" and t or 0
end

local H = {}   -- this run: the log before, each Run's result

-- A header's key: headerSortKey, else a non-empty title.
local function keyOf(info)
    local key = info.headerSortKey
    if not secret(key) and type(key) == "number" then return key end
    local title = info.title
    if not secret(title) and type(title) == "string" and title ~= "" then return title end
    return nil
end

-- Every row shown now: headers with their key and state, quests by ID.
local function snapshot()
    local okN, n, total = QL("GetNumQuestLogEntries")
    if not okN or type(n) ~= "number" then return nil, "GetNumQuestLogEntries: " .. tostring(n) end
    local s = { n = n, total = total, headers = {}, quests = {}, ids = {}, rows = {} }
    for i = 1, n do
        local ok, info = QL("GetInfo", i)
        if ok and type(info) == "table" and not secret(info.isHeader) then
            if info.isHeader then
                local key = info.headerSortKey
                if secret(key) or type(key) ~= "number" then key = nil end
                local title = not secret(info.title) and info.title ~= "" and info.title or nil
                local raw = info.isCollapsed
                s.headers[#s.headers + 1] = { index = i, key = key, title = title,
                                              collapsed = not secret(raw) and raw == true,
                                              raw = secret(raw) and "secret" or tostring(raw) }
                s.rows[#s.rows + 1] = ("%d H %s%s"):format(i, tostring(title), raw == true and " (collapsed)" or "")
            elseif type(info.questID) == "number" and not secret(info.questID) and info.questID > 0 then
                s.quests[#s.quests + 1] = info.questID
                s.ids[info.questID] = true
                s.rows[#s.rows + 1] = ("%d Q %d"):format(i, info.questID)
            end
        end
    end
    return s
end

local function headerKey(h) return h.key or h.title end

local function describe(s)
    local parts = {}
    for _, h in ipairs(s.headers) do
        parts[#parts + 1] = ("%s [isCollapsed=%s, key %s]"):format(tostring(h.title), h.raw, tostring(h.key))
    end
    return ("%d rows, %d of %s quests shown; headers: %s"):format(s.n, #s.quests, tostring(s.total),
        table.concat(parts, ", "))
end

-- QUEST_LOG_UPDATE and refusals, counted from a Run.
local counter = CreateFrame("Frame")
local counts
counter:SetScript("OnEvent", function(_, event, a1, a2)
    if not counts then return end
    if event == "QUEST_LOG_UPDATE" then
        if counts.inside then counts.during = counts.during + 1 else counts.after = counts.after + 1 end
    elseif tostring(a1):find("StakeoutProbe", 1, true) then
        counts.refused[#counts.refused + 1] = event .. " " .. tostring(a2)
    end
end)
for _, e in ipairs({ "QUEST_LOG_UPDATE", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
    pcall(counter.RegisterEvent, counter, e)
end

local function readBefore()
    local s, why = snapshot()
    if not s then error(why, 0) end
    -- What the log says, before any refusal: a header the player collapsed
    -- that reads as expanded is itself the finding.
    say("HD read: " .. describe(s))
    say("HD rows: " .. table.concat(s.rows, " | "))
    local collapsed = 0
    for _, h in ipairs(s.headers) do if h.collapsed then collapsed = collapsed + 1 end end
    if collapsed == 0 then error("no header is collapsed: collapse one with a quest under it, then Read again", 0) end
    H.before = s
    -- Every counted quest listed with a header collapsed: on this client a
    -- collapsed header doesn't hide its quests from GetInfo (if one is under
    -- it: the rows say). That is the finding; the Run still measures the
    -- expand and restore.
    if type(s.total) == "number" and #s.quests >= s.total then
        local line = "HD finding: a header is collapsed and every quest is still listed by GetInfo"
        say(line)
        return true, line
    end
    return true, describe(s)
end

-- Stakeout's way: open from the last row up, read, close what was opened.
local function expandRead(label)
    local before = snapshot()
    if not before then error("the log can't be read", 0) end
    local okC, combat = call(G("InCombatLockdown"))
    counts = { inside = true, during = 0, after = 0, refused = {}, at = now() }
    local opened, errors = {}, {}
    for i = before.n, 1, -1 do
        local ok, info = QL("GetInfo", i)
        if ok and type(info) == "table" and info.isHeader and info.isCollapsed == true then
            local key = keyOf(info)
            -- One it couldn't find again to close stays shut, as in Stakeout.
            if key ~= nil then
                local okE, err = call(G("ExpandQuestHeader"), i)
                if okE then opened[#opened + 1] = key else errors[#errors + 1] = "expand " .. tostring(err) end
            end
        end
    end
    local open = snapshot()
    -- Hidden quests read by ID while their header is open, and the index the
    -- log gives them.
    local hidden, hiddenIds = {}, {}
    for _, id in ipairs(open and open.quests or {}) do
        if not before.ids[id] then
            hiddenIds[#hiddenIds + 1] = id
            local okI, index = QL("GetLogIndexForQuestID", id)
            local okO, objectives = QL("GetQuestObjectives", id)
            hidden[#hidden + 1] = ("%d (index %s, %s objectives)"):format(id, tostring(okI and index),
                okO and type(objectives) == "table" and tostring(#objectives) or "no")
        end
    end
    local want = {}
    for _, k in ipairs(opened) do want[k] = (want[k] or 0) + 1 end
    local okN, n = QL("GetNumQuestLogEntries")
    for i = (okN and n or 0), 1, -1 do
        local ok, info = QL("GetInfo", i)
        if ok and type(info) == "table" and info.isHeader and not info.isCollapsed then
            local key = keyOf(info)
            if key ~= nil and (want[key] or 0) > 0 then
                want[key] = want[key] - 1
                local okK, err = call(G("CollapseQuestHeader"), i)
                if not okK then errors[#errors + 1] = "collapse " .. tostring(err) end
            end
        end
    end
    counts.inside = false
    local after = snapshot()
    -- Collapsed again: what the log answers for them by ID (Stakeout's re-read
    -- of a quest it already knows rests on GetLogIndexForQuestID).
    local byId = {}
    for _, id in ipairs(hiddenIds) do
        local okI, index = QL("GetLogIndexForQuestID", id)
        byId[#byId + 1] = ("%d: %s"):format(id, tostring(okI and index))
    end
    if #byId > 0 then say("HD hidden again, GetLogIndexForQuestID: " .. table.concat(byId, ", ")) end
    -- The player's state: every header as it was, by key (one with no key is
    -- never opened).
    local was, same = {}, true
    for _, h in ipairs(before.headers) do
        if headerKey(h) ~= nil then was[headerKey(h)] = h.collapsed end
    end
    for _, h in ipairs(after and after.headers or {}) do
        if headerKey(h) ~= nil and was[headerKey(h)] ~= h.collapsed then same = false end
    end
    local found = open and #open.quests or 0
    local r = {
        label = label, combat = okC and combat == true, opened = #opened, errors = errors,
        found = found, total = open and open.total, hidden = hidden, restored = same,
        rowsBefore = before.n, rowsAfter = after and after.n, during = counts.during,
        keyed = before.headers[1] and (before.headers[1].key and "headerSortKey" or "title") or "none",
    }
    H[label] = r
    local line = ("HD %s: combat %s, opened %d, found %d of %s quests (hidden ones: %s), headers restored %s "
        .. "(rows %d -> %s), keyed by %s, QUEST_LOG_UPDATE during %d%s"):format(label, tostring(r.combat), r.opened,
        found, tostring(r.total), #hidden > 0 and table.concat(hidden, "; ") or "none", tostring(same), r.rowsBefore,
        tostring(r.rowsAfter), r.keyed, r.during, #errors > 0 and (", errors: " .. table.concat(errors, "; ")) or "")
    say(line)
    return #errors == 0 and same, line
end

-- QUEST_LOG_UPDATE after a Run, and any refusal, 3 s on.
local function settle()
    if not counts then return true, "no run to wait for" end
    if now() - counts.at < 3 then return false, "listening for 3 s" end
    local line = ("HD after the run: QUEST_LOG_UPDATE %d in 3 s; refused: %s"):format(counts.after,
        #counts.refused > 0 and table.concat(counts.refused, "; ") or "none")
    say(line)
    counts = nil
    return true, line
end

Probe:Steps("headers", {
    rev = 1,
    title = "Stakeout: quests under a collapsed quest log header (#115)",
    { text = "Open your quest log (L). Collapse a header that has at least one quest under it (leave another one "
          .. "expanded if you have two). Close the log, then press Read, out of combat.",
      button = "Read", run = readBefore },
    { text = "Press Run: the probe opens every collapsed header, reads every quest, and closes them again "
          .. "after.", button = "Run", run = function() return expandRead("out of combat") end },
    { text = "Listening for the quest log's updates (3 seconds).", wait = settle, timeout = 15 },
    { text = "Open your quest log (L): are the same headers collapsed as before, and does it look as usual?",
      ask = true, screenshot = "quest log after the run" },
    { text = "Close the log. Pull a mob and, while in combat, press Run.", button = "Run",
      run = function()
          local ok, combat = call(G("InCombatLockdown"))
          if not (ok and combat) then error("not in combat yet: pull a mob, then Run", 0) end
          return expandRead("in combat")
      end },
    { text = "Listening for the quest log's updates, and any refusal (3 seconds).", wait = settle, timeout = 15 },
    { text = "Once out of combat, open your quest log: still the same headers collapsed?", ask = true,
      screenshot = "quest log after the combat run" },
})

NS._test = NS._test or {}
NS._test.headers = { H = H, snapshot = snapshot, expandRead = expandRead, readBefore = readBefore, settle = settle }
