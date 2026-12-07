-- RepQuests: core (saved data, character tracking, shared helpers, slash command).

local ADDON, ns = ...

ns.ICON = "Interface\\Icons\\Achievement_Reputation_01"

local DEFAULTS = {
    minimap = { hide = false, angle = 205 },
    showCompleted = true,   -- list filter in the window
    showRepeatable = false, -- repeatable/daily quests (blue !)
    rewardTiles = true,     -- reputation tiles in quest reward panels
    sort = "rep",
    chars = {},             -- [Name-Realm] = { name, classID, raceID, level, completed = { [questID] = true } }
    learned = {},           -- [questID] = { [factionName] = amount } seen at turn-in
}

local function ApplyDefaults(db, defaults)
    for k, v in pairs(defaults) do
        if db[k] == nil then
            db[k] = type(v) == "table" and CopyTable(v) or v
        elseif type(v) == "table" and type(db[k]) == "table" then
            ApplyDefaults(db[k], v)
        end
    end
end

function ns.Print(...)
    print("|cffffd200RepQuests:|r", ...)
end

---------------------------------------------------------------------------
-- Shared helpers
---------------------------------------------------------------------------

function ns.GetQuestieModule(name)
    if not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
    if ok and type(mod) == "table" then return mod end
    return nil
end

function ns.GetQuestieDB()
    local db = ns.GetQuestieModule("QuestieDB")
    if db and type(db.QueryQuestSingle) == "function" then return db end
    return nil
end

local factionNameCache = {}
function ns.FactionName(factionID)
    if not factionID then return nil end
    if factionNameCache[factionID] then return factionNameCache[factionID] end
    local name
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local data = C_Reputation.GetFactionDataByID(factionID)
        name = data and data.name
    end
    if not name and C_MajorFactions and C_MajorFactions.GetMajorFactionData then
        local data = C_MajorFactions.GetMajorFactionData(factionID)
        name = data and data.name
    end
    if not name and GetFactionInfoByID then
        name = GetFactionInfoByID(factionID)
    end
    if name and name ~= "" then factionNameCache[factionID] = name end
    return name ~= "" and name or nil
end

-- Questie's rep values are base values and can be fractional (6.25). The game
-- hands out whole points, rounding down.
function ns.RepWhole(amount)
    if amount >= 0 then return math.floor(amount + 1e-6) end
    return -math.floor(-amount + 1e-6)
end

function ns.FormatRep(amount, exact)
    if exact and amount ~= math.floor(amount) then
        return (("%+.2f"):format(amount):gsub("0+$", ""))
    end
    local n = ns.RepWhole(amount)
    local s = BreakUpLargeNumbers and BreakUpLargeNumbers(math.abs(n)) or tostring(math.abs(n))
    return (n < 0 and "-" or "+") .. s
end

function ns.CharKey()
    return (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

---------------------------------------------------------------------------
-- Character tracking (for the Account tab)
---------------------------------------------------------------------------

local function SnapshotCharacter()
    local key = ns.CharKey()
    local c = ns.db.chars[key] or {}
    ns.db.chars[key] = c
    local _, _, raceID = UnitRace("player")
    local _, _, classID = UnitClass("player")
    c.name = UnitName("player")
    c.realm = GetRealmName()
    c.raceID, c.classID = raceID, classID
    c.class = select(2, UnitClass("player"))
    c.level = UnitLevel("player")
    c.faction = UnitFactionGroup("player")
    local ok, ids = pcall(C_QuestLog.GetAllCompletedQuestIDs)
    if ok and type(ids) == "table" and #ids > 0 then
        local set = {}
        for _, id in ipairs(ids) do set[id] = true end
        c.completed = set
    else
        c.completed = c.completed or {}
    end
end
ns.SnapshotCharacter = SnapshotCharacter

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" and arg1 == ADDON then
        RepQuestsDB = RepQuestsDB or {}
        ApplyDefaults(RepQuestsDB, DEFAULTS)
        ns.db = RepQuestsDB
    elseif event == "PLAYER_LOGIN" then
        SnapshotCharacter()
        if ns.OnLogin then ns.OnLogin() end
    elseif event == "QUEST_TURNED_IN" then
        local c = ns.db and ns.db.chars[ns.CharKey()]
        if c and arg1 then
            c.completed = c.completed or {}
            c.completed[arg1] = true
        end
        if ns.OnQuestTurnedIn then C_Timer.After(0.5, ns.OnQuestTurnedIn) end
    elseif event == "PLAYER_LEVEL_UP" then
        local c = ns.db and ns.db.chars[ns.CharKey()]
        if c then c.level = arg1 or UnitLevel("player") end
    end
end)

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------

SLASH_REPQUESTS1 = "/rep"
SLASH_REPQUESTS2 = "/repquests"
SlashCmdList.REPQUESTS = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "minimap" then
        ns.SetMinimapShown(ns.db.minimap.hide)
    elseif msg == "config" or msg == "options" or msg == "settings" then
        ns.OpenOptions()
    elseif msg == "debug" then
        if ns.RewardDebug then ns.RewardDebug() end
    elseif msg == "help" then
        ns.Print("/rep - open or close the window")
        ns.Print("/rep minimap - show or hide the minimap button")
        ns.Print("/rep config - settings")
    else
        ns.ToggleWindow()
    end
end
