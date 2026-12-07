-- RepQuests: quest data from Questie's database, plus per-character status.

local ADDON, ns = ...
local Data = {}
ns.Data = Data

Data.state = "idle"      -- idle | building | ready | noquestie
Data.quests = {}         -- [questID] = info, for quests that give reputation
Data.byFaction = {}      -- [factionID] = { questID, ... }
Data.factions = {}       -- sorted list of factionIDs that have quests

local QUEST_KEYS = {
    "name", "questLevel", "requiredLevel", "startedBy", "zoneOrSort",
    "preQuestSingle", "preQuestGroup", "exclusiveTo", "requiredRaces", "requiredClasses",
    "requiredSkill", "requiredMinRep", "requiredMaxRep", "questFlags", "specialFlags",
}

local function Query(db, id, key)
    local ok, v = pcall(db.QueryQuestSingle, id, key)
    if ok then return v end
end

-- Bit test that works for masks above 2^31 (Forever's race masks are).
local function HasBit(mask, bit)
    return math.floor(mask / 2 ^ bit) % 2 == 1
end

local function NonEmpty(t)
    return type(t) == "table" and next(t) ~= nil
end

local function Fill(info, db)
    for _, key in ipairs(QUEST_KEYS) do
        info[key] = Query(db, info.id, key)
    end
    info.repeatable = (type(info.specialFlags) == "number" and HasBit(info.specialFlags, 0))
        or (type(info.questFlags) == "number" and (HasBit(info.questFlags, 12) or HasBit(info.questFlags, 15)))
    return info
end

---------------------------------------------------------------------------
-- Building the index (spread over frames so the game doesn't stutter)
---------------------------------------------------------------------------

local waiting = {}

local function Finish(state)
    Data.state = state
    local list = waiting
    waiting = {}
    for _, fn in ipairs(list) do pcall(fn) end
end

function Data.Build(onDone)
    if onDone then waiting[#waiting + 1] = onDone end
    if Data.state == "ready" then Finish("ready") return end
    if Data.state == "building" then return end

    local db = ns.GetQuestieDB()
    if not db or type(db.QuestPointers) ~= "table" or not next(db.QuestPointers) then
        Finish("noquestie")
        return
    end
    Data.state = "building"

    local corrections = ns.GetQuestieModule("QuestieCorrections")
    local hidden = corrections and type(corrections.hiddenQuests) == "table" and corrections.hiddenQuests or {}

    local ids = {}
    for id in pairs(db.QuestPointers) do
        if type(id) == "number" then ids[#ids + 1] = id end
    end

    local quests, byFaction = {}, {}
    local i = 0
    local runner = CreateFrame("Frame")
    runner:SetScript("OnUpdate", function(self)
        local stop = debugprofilestop() + 12
        while i < #ids and debugprofilestop() < stop do
            i = i + 1
            local id = ids[i]
            local rep = not hidden[id] and Query(db, id, "reputationReward")
            if NonEmpty(rep) then
                local info = { id = id, rep = {} }
                for _, r in ipairs(rep) do
                    if type(r) == "table" and type(r[1]) == "number" and type(r[2]) == "number" and r[2] ~= 0 then
                        info.rep[#info.rep + 1] = { factionID = r[1], amount = r[2] }
                    end
                end
                if #info.rep > 0 then
                    Fill(info, db)
                    if info.name then
                        quests[id] = info
                        for _, r in ipairs(info.rep) do
                            byFaction[r.factionID] = byFaction[r.factionID] or {}
                            table.insert(byFaction[r.factionID], id)
                        end
                    end
                end
            end
        end
        Data.progress = i / math.max(1, #ids)
        if i >= #ids then
            self:SetScript("OnUpdate", nil)
            Data.quests, Data.byFaction = quests, byFaction
            local factions = {}
            for fid in pairs(byFaction) do
                if ns.FactionName(fid) then factions[#factions + 1] = fid end
            end
            table.sort(factions, function(a, b) return ns.FactionName(a) < ns.FactionName(b) end)
            Data.factions = factions
            Finish("ready")
        end
    end)
end

-- Any quest (also ones without rep, e.g. earlier steps of a chain).
local extra = {}
function Data.Get(id)
    if Data.quests[id] then return Data.quests[id] end
    if extra[id] ~= nil then return extra[id] or nil end
    local db = ns.GetQuestieDB()
    local info = db and Query(db, id, "name") and Fill({ id = id, rep = {} }, db)
    extra[id] = info or false
    return info
end

function Data.RepFor(info, factionID)
    for _, r in ipairs(info.rep) do
        if r.factionID == factionID then return r.amount end
    end
    return 0
end

---------------------------------------------------------------------------
-- Standing
---------------------------------------------------------------------------

-- Classic standing thresholds (Hated .. Exalted).
local THRESHOLDS = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000, 42999 }

function Data.Standing(factionID)
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local d = C_Reputation.GetFactionDataByID(factionID)
        if d and d.name and d.reaction and d.reaction > 0 then
            return {
                name = d.name, reaction = d.reaction, value = d.currentStanding or 0,
                min = d.currentReactionThreshold or 0, max = d.nextReactionThreshold or 0,
            }
        end
    end
    if GetFactionInfoByID then
        local name, _, reaction, barMin, barMax, value = GetFactionInfoByID(factionID)
        if name and reaction and reaction > 0 then
            return { name = name, reaction = reaction, value = value or 0, min = barMin or 0, max = barMax or 0 }
        end
    end
end

-- Where a standing value lands: reaction index, progress into it, size of it.
function Data.Project(value)
    local reaction = 1
    for r = 1, 8 do
        if value >= THRESHOLDS[r] then reaction = r end
    end
    local lo, hi = THRESHOLDS[reaction], THRESHOLDS[reaction + 1] or THRESHOLDS[9]
    return reaction, value - lo, hi - lo
end

function Data.StandingLabel(reaction)
    return _G["FACTION_STANDING_LABEL" .. tostring(reaction)] or "?"
end

---------------------------------------------------------------------------
-- Eligibility and status
---------------------------------------------------------------------------

-- A profile answers "can this character do it / has it been done". The
-- player profile asks the game; the account profile combines saved characters.

local function CharEligible(info, raceID, classID, isDone)
    if info.requiredSkill and (type(info.requiredSkill) ~= "table" or next(info.requiredSkill)) and info.requiredSkill ~= 0 then
        return false -- profession quests are left out
    end
    local races = tonumber(info.requiredRaces)
    if races and races ~= 0 and raceID and not HasBit(races, raceID - 1) then return false end
    local classes = tonumber(info.requiredClasses)
    if classes and classes ~= 0 and classID and not HasBit(classes, classID - 1) then return false end
    if NonEmpty(info.exclusiveTo) and not isDone(info.id) then
        for _, other in ipairs(info.exclusiveTo) do
            if isDone(other) then return false end
        end
    end
    return true
end

local function PrereqsMet(info, isDone)
    if NonEmpty(info.preQuestGroup) then
        for _, p in ipairs(info.preQuestGroup) do
            if not isDone(p) then return false end
        end
    end
    if NonEmpty(info.preQuestSingle) then
        local any = false
        for _, p in ipairs(info.preQuestSingle) do
            if isDone(p) then any = true break end
        end
        if not any then return false end
    end
    return true
end

local function MinRepMet(info)
    local req = info.requiredMinRep
    if type(req) ~= "table" or not req[1] then return true end
    local s = Data.Standing(req[1])
    return s ~= nil and s.value >= (req[2] or 0)
end

local function MaxRepOk(info)
    local req = info.requiredMaxRep
    if type(req) ~= "table" or not req[1] then return true end
    local s = Data.Standing(req[1])
    return not s or s.value < (req[2] or 0)
end

local function PlayerIsDone(id)
    return C_QuestLog.IsQuestFlaggedCompleted(id) and true or false
end

local function PlayerProfile()
    local _, _, raceID = UnitRace("player")
    local _, _, classID = UnitClass("player")
    local p = { mode = "character" }
    p.IsDone = PlayerIsDone
    function p.IsEligible(info)
        return CharEligible(info, raceID, classID, PlayerIsDone) and (PlayerIsDone(info.id) or MaxRepOk(info))
    end
    function p.Status(info)
        if PlayerIsDone(info.id) then return "done" end
        if C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(info.id) then
            return (C_QuestLog.IsComplete and C_QuestLog.IsComplete(info.id)) and "complete" or "active"
        end
        if not PrereqsMet(info, PlayerIsDone) then return "locked" end
        if not MinRepMet(info) then return "lockedrep" end
        if (tonumber(info.requiredLevel) or 0) > UnitLevel("player") then return "level" end
        return "available"
    end
    return p
end

local function AccountProfile()
    local chars = {}
    for key, c in pairs(ns.db.chars) do
        if c.completed then chars[#chars + 1] = c end
    end
    table.sort(chars, function(a, b) return (a.name or "") < (b.name or "") end)
    local player = PlayerProfile()
    local function charDone(c) return function(id) return c.completed[id] == true end end
    local p = { mode = "account", chars = chars }
    function p.IsDone(id)
        for _, c in ipairs(chars) do if c.completed[id] then return true end end
        return PlayerIsDone(id)
    end
    function p.IsEligible(info)
        for _, c in ipairs(chars) do
            if CharEligible(info, c.raceID, c.classID, charDone(c)) then return true end
        end
        return false
    end
    function p.Status(info)
        if p.IsDone(info.id) then return "done" end
        if player.IsEligible(info) then return player.Status(info) end
        return "other"
    end
    -- Which saved characters could do it, and whether they have.
    function p.Characters(info)
        local list = {}
        for _, c in ipairs(chars) do
            if CharEligible(info, c.raceID, c.classID, charDone(c)) then
                list[#list + 1] = { char = c, done = c.completed[info.id] == true }
            end
        end
        return list
    end
    return p
end

function Data.Profile(mode)
    if mode == "account" then return AccountProfile() end
    return PlayerProfile()
end

---------------------------------------------------------------------------
-- Faction lists and summaries
---------------------------------------------------------------------------

-- Quests for a faction that this profile can do (respecting the repeatable setting).
function Data.FactionQuests(factionID, profile)
    local out = {}
    for _, id in ipairs(Data.byFaction[factionID] or {}) do
        local info = Data.quests[id]
        if info and (ns.db.showRepeatable or not info.repeatable) and profile.IsEligible(info) then
            out[#out + 1] = info
        end
    end
    return out
end

function Data.FactionSummary(factionID, profile)
    local s = { factionID = factionID, name = ns.FactionName(factionID), total = 0, done = 0, remaining = 0, count = 0, left = 0 }
    for _, info in ipairs(Data.FactionQuests(factionID, profile)) do
        local amount = Data.RepFor(info, factionID)
        s.count = s.count + 1
        if profile.IsDone(info.id) then
            s.done = s.done + 1
        elseif not info.repeatable then
            s.left = s.left + 1
            s.remaining = s.remaining + amount
        end
    end
    return s
end

---------------------------------------------------------------------------
-- Chains
---------------------------------------------------------------------------

-- Every quest that has to be done before this one, oldest first, ending with
-- the quest itself. Where any one of several quests unlocks it, the one you
-- did (or can do) is used.
function Data.Chain(id, profile)
    local out, seen = {}, {}
    local function visit(qid, depth)
        if seen[qid] or depth > 30 then return end
        seen[qid] = true
        local q = Data.Get(qid)
        if q then
            if NonEmpty(q.preQuestGroup) then
                for _, p in ipairs(q.preQuestGroup) do visit(p, depth + 1) end
            end
            if NonEmpty(q.preQuestSingle) then
                local pick
                for _, p in ipairs(q.preQuestSingle) do
                    if profile.IsDone(p) then pick = p break end
                end
                if not pick then
                    for _, p in ipairs(q.preQuestSingle) do
                        local pq = Data.Get(p)
                        if pq and profile.IsEligible(pq) then pick = p break end
                    end
                end
                if pick then visit(pick, depth + 1) end
            end
        end
        out[#out + 1] = qid
    end
    visit(id, 0)
    return out
end

-- Status of any quest (chain steps may not give rep).
function Data.StepStatus(id, profile)
    local q = Data.Get(id)
    if not q then return profile.IsDone(id) and "done" or "locked" end
    return profile.Status(q)
end

---------------------------------------------------------------------------
-- Quest givers and map pins
---------------------------------------------------------------------------

local function AreaName(areaID)
    if not areaID or areaID <= 0 then return nil end
    local name = C_Map.GetAreaInfo and C_Map.GetAreaInfo(areaID)
    return name ~= "" and name or nil
end
Data.AreaName = AreaName

local function PickSpawn(spawns, preferArea)
    if type(spawns) ~= "table" then return nil end
    local areaID, coords
    if preferArea and type(spawns[preferArea]) == "table" and spawns[preferArea][1] then
        areaID, coords = preferArea, spawns[preferArea][1]
    else
        for a, list in pairs(spawns) do
            if type(list) == "table" and type(list[1]) == "table" then
                areaID, coords = a, list[1]
                break
            end
        end
    end
    if areaID and coords and coords[1] and coords[1] >= 0 then
        return areaID, coords[1], coords[2]
    end
end

-- { name, kind = "npc"|"object"|"item", areaID, x, y } for whoever starts the quest.
local giverCache = {}
local GiverUncached

function Data.Giver(info)
    if not info then return nil end
    local cached = giverCache[info.id]
    if cached == nil then
        cached = GiverUncached(info) or false
        giverCache[info.id] = cached
    end
    return cached or nil
end

function GiverUncached(info)
    local db = ns.GetQuestieDB()
    local sb = info and info.startedBy
    if not db or type(sb) ~= "table" then return nil end
    local zone = tonumber(info.zoneOrSort)
    local function from(kind, query, list)
        if type(list) ~= "table" or not list[1] or not db[query] then return nil end
        local id = list[1]
        local okN, name = pcall(db[query], id, "name")
        local okS, spawns = pcall(db[query], id, "spawns")
        local areaID, x, y = PickSpawn(okS and spawns, zone)
        return { kind = kind, id = id, name = okN and name or nil, areaID = areaID, x = x, y = y }
    end
    local g = from("npc", "QueryNPCSingle", sb[1]) or from("object", "QueryObjectSingle", sb[2])
    if g then return g end
    if type(sb[3]) == "table" and sb[3][1] then
        local id = sb[3][1]
        local ok, name = pcall(db.QueryItemSingle or function() end, id, "name")
        return { kind = "item", id = id, name = ok and name or nil }
    end
end

function Data.ZoneText(info)
    local z = tonumber(info.zoneOrSort)
    return AreaName(z)
end

function Data.UiMapID(areaID)
    local zoneDB = ns.GetQuestieModule("ZoneDB")
    if zoneDB and zoneDB.GetUiMapIdByAreaId then
        local ok, mapID = pcall(zoneDB.GetUiMapIdByAreaId, zoneDB, areaID)
        if ok and mapID then return mapID end
    end
end

function Data.CanPin(g)
    return g and g.areaID and g.x and Data.UiMapID(g.areaID) ~= nil
end

function Data.SetPin(g, title)
    local mapID = g and g.areaID and Data.UiMapID(g.areaID)
    if not mapID or not g.x then
        ns.Print("No map location known for this quest.")
        return
    end
    local x, y = g.x / 100, g.y / 100
    local where = ("%s (%s %.1f, %.1f)"):format(g.name or title or "?", AreaName(g.areaID) or "?", g.x, g.y)
    if TomTom and TomTom.AddWaypoint then
        TomTom:AddWaypoint(mapID, x, y, { title = title, from = "RepQuests", persistent = false })
        ns.Print("TomTom waypoint: " .. where)
        return
    end
    if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(mapID) then
        ns.Print("The map doesn't allow a pin there: " .. where)
        return
    end
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
    ns.Print("Map pin set: " .. where)
end
