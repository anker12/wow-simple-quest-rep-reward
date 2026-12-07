-- /qrr probe: one-off check of what data and art this client offers, for
-- planning the RepQuests window. Results open in a copyable text box and are
-- also saved in QuestRepRewardDB._probe.

local out

local function Ser(v, depth)
    depth = depth or 0
    if type(v) ~= "table" then return tostring(v) end
    if depth > 3 then return "{...}" end
    local parts, n = {}, 0
    for k, val in pairs(v) do
        n = n + 1
        if n > 12 then parts[#parts + 1] = "..."; break end
        parts[#parts + 1] = (type(k) == "number" and "" or (tostring(k) .. "=")) .. Ser(val, depth + 1)
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

local function L(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
    out[#out + 1] = table.concat(t, " ")
end

local QUEST_KEYS = {
    "name", "questLevel", "requiredLevel", "reputationReward", "startedBy", "finishedBy",
    "zoneOrSort", "preQuestSingle", "preQuestGroup", "nextQuestInChain", "exclusiveTo",
    "requiredRaces", "requiredClasses", "requiredSkill", "requiredMinRep", "questFlags",
    "specialFlags", "parentQuest", "childQuests",
}

local function ProbeQuestie(questIDs)
    if not QuestieLoader then L("Questie: QuestieLoader missing"); return end
    local ok, db = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    if not ok or type(db) ~= "table" then L("Questie: QuestieDB import failed", db); return end
    L("Questie version:", C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("Questie", "Version"))
    L("QuestieDB functions:", type(db.QueryQuestSingle), type(db.QueryNPCSingle), type(db.QueryObjectSingle),
      type(db.QueryItemSingle), "| QuestPointers:", type(db.QuestPointers))

    -- How big is the quest DB, and how many quests give rep?
    if type(db.QuestPointers) == "table" then
        local total, withRep, maxID = 0, 0, 0
        for id in pairs(db.QuestPointers) do
            total = total + 1
            if type(id) == "number" and id > maxID then maxID = id end
            local okR, rep = pcall(db.QueryQuestSingle, id, "reputationReward")
            if okR and type(rep) == "table" and next(rep) then withRep = withRep + 1 end
        end
        L("Quests in DB:", total, "| with rep:", withRep, "| highest ID:", maxID)
    end

    for _, qid in ipairs(questIDs) do
        L("")
        L("== quest", qid, "| completed:", C_QuestLog.IsQuestFlaggedCompleted and tostring(C_QuestLog.IsQuestFlaggedCompleted(qid)))
        for _, key in ipairs(QUEST_KEYS) do
            local okQ, val = pcall(db.QueryQuestSingle, qid, key)
            if not okQ then L("  " .. key .. ": ERROR", val)
            elseif val ~= nil then L("  " .. key .. ":", Ser(val)) end
        end
        local okS, startedBy = pcall(db.QueryQuestSingle, qid, "startedBy")
        local npcs = okS and type(startedBy) == "table" and startedBy[1]
        if type(npcs) == "table" and npcs[1] then
            local npc = npcs[1]
            local okN, name = pcall(db.QueryNPCSingle, npc, "name")
            local okP, spawns = pcall(db.QueryNPCSingle, npc, "spawns")
            local okZ, zone = pcall(db.QueryNPCSingle, npc, "zoneID")
            L("  giver NPC", npc, okN and name, "| zoneID:", okZ and zone, "| spawns:", okP and Ser(spawns) or spawns)
        end
    end
end

local TEXTURES = {
    "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal",
    "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal-Desaturated",
    "Interface\\AchievementFrame\\UI-Achievement-Shields",
    "Interface\\AchievementFrame\\UI-Achievement-Shields-NoPoints",
    "Interface\\AchievementFrame\\UI-Achievement-Category-Background",
    "Interface\\AchievementFrame\\UI-Achievement-Borders",
    "Interface\\AchievementFrame\\UI-Achievement-Header",
    "Interface\\AchievementFrame\\UI-Achievement-StatsBackground",
    "Interface\\AchievementFrame\\UI-Achievement-AchievementBackground",
    "Interface\\AchievementFrame\\UI-Achievement-Progressive-Shield",
    "Interface\\AchievementFrame\\UI-Achievement-Alert-Background",
    "Interface\\AchievementFrame\\UI-Achievement-WoodBorder",
    "Interface\\AchievementFrame\\UI-Achievement-MetalBorder",
    "Interface\\AchievementFrame\\UI-Achievement-Parchment",
    "Interface\\AchievementFrame\\UI-Achievement-TinyShield",
}

local ATLASES = {
    "UI-Achievement-Header", "ui-achievement-shield-1", "UI-Achievement-Tab", "achievementcompare-YellowBorder",
    "UI-Achievement-Guild-Header", "QuestNormal", "QuestRepeatableTurnin", "QuestDaily", "QuestTurnin",
    "Quest-Campaign-Available", "QuestSharing-QuestLog-Active", "Waypoint-MapPin-ChatIcon", "UI-HUD-Minimap-Tracking-Mouseover",
}

local function ProbeArt()
    L("")
    L("Blizzard_AchievementUI:", C_AddOns and C_AddOns.GetAddOnInfo and Ser({ C_AddOns.GetAddOnInfo("Blizzard_AchievementUI") }),
      "| AchievementFrame:", tostring(AchievementFrame ~= nil))
    local holder = CreateFrame("Frame")
    local tex = holder:CreateTexture()
    for _, path in ipairs(TEXTURES) do
        local ok = tex:SetTexture(path)
        L("tex", ok and "OK  " or "MISS", path)
    end
    for _, atlas in ipairs(ATLASES) do
        local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
        L("atlas", info and "OK  " or "MISS", atlas)
    end
    L("")
    L("APIs: GetAllCompletedQuestIDs", type(C_QuestLog.GetAllCompletedQuestIDs),
      "| SetUserWaypoint", type(C_Map and C_Map.SetUserWaypoint),
      "| SetSuperTrackedUserWaypoint", type(C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint),
      "| TomTom", tostring(TomTom ~= nil), "| LibStub", tostring(LibStub ~= nil),
      "| ReputationFrame", tostring(ReputationFrame ~= nil),
      "| C_Reputation.GetNumFactions", type(C_Reputation and C_Reputation.GetNumFactions))
    local okC, done = pcall(C_QuestLog.GetAllCompletedQuestIDs)
    L("completed quests on this character:", okC and type(done) == "table" and #done or tostring(done))
    local _, race = UnitRace("player")
    local _, class = UnitClass("player")
    L("player:", race, class, UnitFactionGroup("player"), "level", UnitLevel("player"))
end

local function ShowText(text)
    local f = QRRProbeFrame
    if not f then
        f = CreateFrame("Frame", "QRRProbeFrame", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(560, 420)
        f:SetPoint("CENTER")
        f:SetMovable(true); f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        if f.TitleText then f.TitleText:SetText("QRR probe: Ctrl+A, Ctrl+C") end
        local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 12, -30)
        sf:SetPoint("BOTTOMRIGHT", -30, 10)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true)
        eb:SetAutoFocus(false)
        eb:SetFontObject(ChatFontNormal)
        eb:SetWidth(500)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        sf:SetScrollChild(eb)
        f.eb = eb
    end
    f.eb:SetText(text)
    f:Show()
    f.eb:SetFocus()
    f.eb:HighlightText()
end

function QRR_RunProbe()
    out = {}
    local ids = {}
    local seen = {}
    local function add(id) if id and id ~= 0 and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
    add(C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest())
    -- Forever's own IDs and classic ones seen so far.
    for _, id in ipairs({ 95267, 98418, 97977, 99046, 475, 486, 935, 5923 }) do add(id) end

    local ok, err = pcall(ProbeQuestie, ids)
    if not ok then L("Questie probe error:", err) end
    ok, err = pcall(ProbeArt)
    if not ok then L("Art probe error:", err) end

    local text = table.concat(out, "\n")
    QuestRepRewardDB._probe = text
    ShowText(text)
end
