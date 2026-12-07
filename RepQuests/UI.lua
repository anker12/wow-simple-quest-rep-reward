-- RepQuests: the main window, styled after the achievements window.

local ADDON, ns = ...
local Data = ns.Data
local UI = {}
ns.UI = UI

local ACH = "Interface\\AchievementFrame\\"
local GOLD = { 1, 0.675, 0.125 }
local RED_BORDER = { 0.7, 0.15, 0.05 }
local WOWHEAD = "https://www.wowhead.com/forever/quest="

local CAT_WIDTH = 175
local ROW_HEIGHT = 62

local frame                 -- main window
local mode = "character"    -- character | account
local selected = "summary"  -- "summary" or a factionID
local expanded = {}         -- [questID] = true
local searchText = ""
local profile
local summaries          -- cached per refresh: faction summaries with quests

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function Tex(parent, layer, file, l, r, t, b)
    local tex = parent:CreateTexture(nil, layer)
    if file then tex:SetTexture(file) end
    if l then tex:SetTexCoord(l, r, t, b) end
    return tex
end

local function FS(parent, layer, font, fallback)
    local ok, fs = pcall(parent.CreateFontString, parent, nil, layer, font)
    if ok and fs then return fs end
    return parent:CreateFontString(nil, layer, fallback or "GameFontHighlight")
end

local function SetAtlasOrTexture(tex, atlas, file)
    if atlas and C_Texture.GetAtlasInfo(atlas) then
        tex:SetAtlas(atlas)
    else
        tex:SetTexture(file or ns.ICON)
        tex:SetTexCoord(0, 1, 0, 1)
    end
end

local function GoldBorder(parent)
    local b = CreateFrame("Frame", nil, parent, "TooltipBorderBackdropTemplate")
    b:SetAllPoints()
    b:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3])
    b:SetFrameLevel(parent:GetFrameLevel() + 3)
    b:EnableMouse(false)
    return b
end

local function Color(text, r, g, b)
    return ("|cff%02x%02x%02x%s|r"):format(math.floor(r * 255), math.floor(g * 255), math.floor(b * 255), text)
end

local function StandingColor(reaction)
    local c = FACTION_BAR_COLORS and FACTION_BAR_COLORS[reaction]
    if c then return c.r, c.g, c.b end
    return 0, 0.6, 0
end

local function QuestName(id)
    local q = Data.Get(id)
    return q and q.name or ("Quest " .. id)
end

-- Icon + one-line explanation for a quest's status.
local STATUS = {
    done      = { file = "Interface\\RaidFrame\\ReadyCheck-Ready", text = "Completed", color = { 0.1, 1, 0.1 } },
    complete  = { atlas = "QuestTurnin", text = "Ready to turn in", color = { 1, 0.82, 0 } },
    active    = { atlas = "QuestTurnin", grey = true, text = "In your quest log", color = { 1, 1, 1 } },
    available = { atlas = "QuestNormal", text = "Available", color = { 1, 0.82, 0 } },
    level     = { atlas = "QuestNormal", grey = true, text = "Requires level %d", color = { 1, 0.3, 0.3 } },
    locked    = { atlas = "QuestNormal", grey = true, text = "Requires: %s", color = { 1, 0.3, 0.3 } },
    lockedrep = { atlas = "QuestNormal", grey = true, text = "Requires more reputation", color = { 1, 0.3, 0.3 } },
    other     = { atlas = "QuestNormal", grey = true, text = "Another character can do this", color = { 0.7, 0.7, 0.7 } },
}

local function SetStatusIcon(tex, status, repeatable)
    local s = STATUS[status] or STATUS.available
    local atlas = s.atlas
    if repeatable and status == "available" then atlas = "QuestDaily" end
    SetAtlasOrTexture(tex, atlas, s.file)
    tex:SetDesaturated(s.grey and true or false)
    tex:SetAlpha(s.grey and 0.75 or 1)
end

local function FirstMissingPrereq(info)
    local function undone(list, all)
        if type(list) ~= "table" then return nil end
        for _, p in ipairs(list) do
            if not profile.IsDone(p) then return p end
        end
    end
    return undone(info.preQuestGroup) or (type(info.preQuestSingle) == "table" and info.preQuestSingle[1])
end

local function StatusText(info, status)
    local s = STATUS[status] or STATUS.available
    local text = s.text
    if status == "level" then
        text = text:format(tonumber(info.requiredLevel) or 0)
    elseif status == "locked" then
        local p = FirstMissingPrereq(info)
        text = p and text:format(QuestName(p)) or "Requires an earlier quest"
    elseif status == "available" and info.repeatable then
        text = "Repeatable"
    end
    return Color(text, s.color[1], s.color[2], s.color[3])
end

---------------------------------------------------------------------------
-- Filters (zone, level, status) and sorting
---------------------------------------------------------------------------

local STATUS_GROUPS = {
    { key = "available", label = "Available" },
    { key = "active",    label = "In your quest log" },
    { key = "locked",    label = "Needs an earlier quest" },
    { key = "level",     label = "Needs a higher level" },
    { key = "done",      label = "Completed" },
}
local GROUP_OF = {
    available = "available", other = "available", complete = "active", active = "active",
    locked = "locked", lockedrep = "locked", level = "level", done = "done",
}

local function F()
    local f = ns.db.filters
    if not f then
        f = { status = {}, levelMode = "all", ranges = {}, zone = nil }
        for _, g in ipairs(STATUS_GROUPS) do f.status[g.key] = true end
        f.status.done = ns.db.showCompleted ~= false
        ns.db.filters = f
    end
    return f
end

local function FiltersAreDefault()
    local f = F()
    for _, g in ipairs(STATUS_GROUPS) do
        if not f.status[g.key] then return false end
    end
    return f.levelMode == "all" and f.zone == nil and not ns.db.showRepeatable
end

local function ResetFilters()
    local f = F()
    for _, g in ipairs(STATUS_GROUPS) do f.status[g.key] = true end
    f.levelMode, f.zone = "all", nil
    wipe(f.ranges)
    ns.db.showRepeatable = false
    ns.db.showCompleted = true
end

local function QuestLevel(info)
    return tonumber(info.questLevel) or tonumber(info.requiredLevel) or 0
end

local function Bracket(level)
    return math.floor((math.max(1, level) - 1) / 10)
end

local function BracketLabel(b)
    return ("Levels %d–%d"):format(b * 10 + 1, b * 10 + 10)
end

local function CurrentZoneName()
    local mapID = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local info = mapID and C_Map.GetMapInfo(mapID)
    return info and info.name
end

local function ZoneOf(info)
    return Data.ZoneText(info) or "Other"
end

-- ignoreDone: the summary counts completed quests even when they're hidden.
local function PassesFilters(info, status, ignoreDone)
    local f = F()
    local group = GROUP_OF[status] or "available"
    if not f.status[group] and not (ignoreDone and group == "done") then return false end
    if f.levelMode ~= "all" then
        local me = UnitLevel("player")
        if f.levelMode == "near" then
            if math.abs(QuestLevel(info) - me) > 5 then return false end
        elseif f.levelMode == "upto" then
            if (tonumber(info.requiredLevel) or QuestLevel(info)) > me then return false end
        elseif f.levelMode == "ranges" then
            if not f.ranges[Bracket(QuestLevel(info))] then return false end
        end
    end
    if f.zone then
        local want = f.zone == "current" and CurrentZoneName() or f.zone
        if ZoneOf(info) ~= want then return false end
    end
    return true
end

local function FilterSummaryText()
    if FiltersAreDefault() then return nil end
    local f, parts = F(), {}
    if f.zone then parts[#parts + 1] = f.zone == "current" and ("Current zone (" .. (CurrentZoneName() or "?") .. ")") or f.zone end
    if f.levelMode == "near" then parts[#parts + 1] = "Near my level"
    elseif f.levelMode == "upto" then parts[#parts + 1] = "Up to my level"
    elseif f.levelMode == "ranges" then
        local list = {}
        for b in pairs(f.ranges) do list[#list + 1] = b end
        table.sort(list)
        for i, b in ipairs(list) do list[i] = ("%d–%d"):format(b * 10 + 1, b * 10 + 10) end
        parts[#parts + 1] = "Levels " .. table.concat(list, ", ")
    end
    local hidden = {}
    for _, g in ipairs(STATUS_GROUPS) do
        if not f.status[g.key] then hidden[#hidden + 1] = g.label:lower() end
    end
    if #hidden > 0 then parts[#parts + 1] = "hiding " .. table.concat(hidden, ", ") end
    if ns.db.showRepeatable then parts[#parts + 1] = "with repeatables" end
    return "Filtered: " .. table.concat(parts, " · ")
end

-- All quests the current view draws from (one faction, or every faction).
local function ViewPool()
    local pool, seen = {}, {}
    local factions = selected ~= "summary" and { selected } or Data.factions
    for _, fid in ipairs(factions) do
        for _, info in ipairs(Data.FactionQuests(fid, profile)) do
            if not seen[info.id] then seen[info.id] = true; pool[#pool + 1] = info end
        end
    end
    return pool
end

local function SetupFilterMenu(dropdown)
    dropdown:SetupMenu(function(_, root)
        local f = F()
        root:CreateTitle("Status")
        for _, g in ipairs(STATUS_GROUPS) do
            root:CreateCheckbox(g.label,
                function() return f.status[g.key] end,
                function() f.status[g.key] = not f.status[g.key]; if g.key == "done" then ns.db.showCompleted = f.status.done end; UI.Refresh() end)
        end
        root:CreateCheckbox("|cff4fa3ffRepeatable and daily quests|r",
            function() return ns.db.showRepeatable end,
            function() ns.db.showRepeatable = not ns.db.showRepeatable; UI.Refresh() end)

        root:CreateDivider()
        local levels = root:CreateButton("Level")
        local function setMode(mode) f.levelMode = mode; wipe(f.ranges); UI.Refresh() end
        levels:CreateRadio("All levels", function() return f.levelMode == "all" end, function() setMode("all") end)
        levels:CreateRadio(("Near my level (%d ±5)"):format(UnitLevel("player")), function() return f.levelMode == "near" end, function() setMode("near") end)
        levels:CreateRadio("Up to my level", function() return f.levelMode == "upto" end, function() setMode("upto") end)
        levels:CreateDivider()
        local brackets, list = {}, {}
        for _, info in ipairs(ViewPool()) do
            local b = Bracket(QuestLevel(info))
            if not brackets[b] then brackets[b] = 0; list[#list + 1] = b end
            brackets[b] = brackets[b] + 1
        end
        table.sort(list)
        for _, b in ipairs(list) do
            levels:CreateCheckbox(("%s |cff999999(%d)|r"):format(BracketLabel(b), brackets[b]),
                function() return f.levelMode == "ranges" and f.ranges[b] end,
                function()
                    if f.levelMode ~= "ranges" then wipe(f.ranges); f.levelMode = "ranges" end
                    f.ranges[b] = not f.ranges[b] or nil
                    if not next(f.ranges) then f.levelMode = "all" end
                    UI.Refresh()
                end)
        end

        local zones = root:CreateButton("Zone")
        local function setZone(z) f.zone = z; UI.Refresh() end
        zones:CreateRadio("All zones", function() return f.zone == nil end, function() setZone(nil) end)
        zones:CreateRadio(("Current zone |cff999999(%s)|r"):format(CurrentZoneName() or "?"), function() return f.zone == "current" end, function() setZone("current") end)
        zones:CreateDivider()
        local counts, names = {}, {}
        for _, info in ipairs(ViewPool()) do
            local z = ZoneOf(info)
            if not counts[z] then counts[z] = 0; names[#names + 1] = z end
            counts[z] = counts[z] + 1
        end
        table.sort(names)
        for _, z in ipairs(names) do
            zones:CreateRadio(("%s |cff999999(%d)|r"):format(z, counts[z]), function() return f.zone == z end, function() setZone(z) end)
        end
        if zones.SetScrollMode then zones:SetScrollMode(400) end
    end)
    if dropdown.SetDefaultCallback then
        dropdown:SetDefaultCallback(function() ResetFilters(); UI.Refresh() end)
        dropdown:SetIsDefaultCallback(FiltersAreDefault)
    end
end

local SORT_LABELS = { rep = "Reputation", level = "Level", name = "Name", zone = "Zone" }

local function SetupSortMenu(dropdown)
    dropdown:SetupMenu(function(_, root)
        for _, key in ipairs({ "rep", "level", "name", "zone" }) do
            root:CreateRadio(SORT_LABELS[key], function() return ns.db.sort == key end, function() ns.db.sort = key; UI.RefreshList() end)
        end
        root:CreateDivider()
        root:CreateCheckbox("Group by zone", function() return ns.db.groupByZone end,
            function() ns.db.groupByZone = not ns.db.groupByZone; UI.RefreshList() end)
    end)
    if dropdown.SetSelectionText then
        dropdown:SetSelectionText(function() return "Sort: " .. (SORT_LABELS[ns.db.sort] or "Reputation") end)
    end
end

---------------------------------------------------------------------------
-- Tabs (achievement-window style)
---------------------------------------------------------------------------

local function CreateTab(parent, text, id, onClick)
    local tab = CreateFrame("Button", nil, parent)
    tab:SetSize(115, 32)
    tab:SetID(id)
    local H = ACH .. "UI-Achievement-Header"
    local function piece(key, w, h, l, r, point, x, hl)
        local t = Tex(tab, hl and "HIGHLIGHT" or "BACKGROUND", H, l, r, 0.76953125, 1.0)
        t:SetSize(w, h)
        if hl then t:SetBlendMode("ADD") end
        tab[key] = t
        return t
    end
    for _, active in ipairs({ true, false }) do
        local h = active and 59 or 49
        local suffix = active and "Active" or ""
        local L = piece("Left" .. suffix, 21, h, 0.47265625, 0.513671875)
        L:SetPoint("TOPLEFT", -4, 0)
        local R = piece("Right" .. suffix, 18, h, 0.685546875, 0.720703125)
        R:SetPoint("TOPRIGHT", 4, 0)
        local M = piece("Middle" .. suffix, 88, h, 0.513671875, 0.685546875)
        M:SetPoint("LEFT", L, "RIGHT")
        M:SetPoint("RIGHT", R, "LEFT")
    end
    local hl = Tex(tab, "HIGHLIGHT", H, 0.783203125, 0.923828125, 0.76953125, 1.0)
    hl:SetBlendMode("ADD")
    hl:SetPoint("TOPLEFT", tab.Left, "TOPLEFT", 10, 0)
    hl:SetPoint("BOTTOMRIGHT", tab.Right, "BOTTOMRIGHT", -10, 0)

    tab.Text = FS(tab, "OVERLAY", "GameFontNormalSmall")
    tab.Text:SetPoint("CENTER", 0, -3)
    tab.Text:SetText(text)
    tab:SetWidth(math.max(115, tab.Text:GetStringWidth() + 60))

    function tab:SetSelected(on)
        for _, k in ipairs({ "Left", "Middle", "Right" }) do
            self[k .. "Active"]:SetShown(on)
            self[k]:SetShown(not on)
            self[k]:SetVertexColor(0.6, 0.6, 0.6)
        end
        self.Text:SetFontObject(on and "GameFontHighlightSmall" or "GameFontNormalSmall")
    end
    tab:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
        onClick(id)
    end)
    return tab
end

---------------------------------------------------------------------------
-- Main frame
---------------------------------------------------------------------------

local function BuildFrame()
    local f = CreateFrame("Frame", "RepQuestsFrame", UIParent, "BackdropTemplate")
    f:SetSize(768, 500)
    f:SetPoint("CENTER", 0, 20)
    f:SetFrameStrata("MEDIUM")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:Hide()
    if BACKDROP_ACHIEVEMENTS_0_64 then f:SetBackdrop(BACKDROP_ACHIEVEMENTS_0_64) end
    tinsert(UISpecialFrames, "RepQuestsFrame")

    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", 16, -16)
    bg:SetPoint("BOTTOMRIGHT", -16, 16)
    if C_Texture.GetAtlasInfo("UI-Background-Rock-Brown") then bg:SetAtlas("UI-Background-Rock-Brown") else bg:SetColorTexture(0.12, 0.09, 0.06) end

    -- Metal and wood borders, as on the achievements window.
    local mb = ACH .. "UI-Achievement-MetalBorder-"
    local t = Tex(f, "ARTWORK", mb .. "Left", 0, 1, 0, .87); t:SetSize(16, 436); t:SetPoint("LEFT", 14, 0)
    t = Tex(f, "ARTWORK", mb .. "Left", 1, 0, .87, 0); t:SetSize(16, 436); t:SetPoint("RIGHT", -13, 0)
    t = Tex(f, "ARTWORK", mb .. "Top", 0, .87, 1, 0); t:SetHeight(16); t:SetPoint("BOTTOMLEFT", 28, 13); t:SetPoint("BOTTOMRIGHT", -28, 13)
    t = Tex(f, "ARTWORK", mb .. "Top", .87, 0, 0, 1); t:SetHeight(16); t:SetPoint("TOPLEFT", 28, -12); t:SetPoint("TOPRIGHT", -28, -12)
    local function joint(point, x, y, l, r, tp, b)
        local j = Tex(f, "OVERLAY", mb .. "Joint", l, r, tp, b); j:SetSize(32, 32); j:SetPoint(point, x, y)
    end
    joint("TOPLEFT", 9, -7, 1, 0, 1, 0); joint("TOPRIGHT", -8, -7, 0, 1, 1, 0)
    joint("BOTTOMLEFT", 9, 8, 1, 0, 0, 1); joint("BOTTOMRIGHT", -8, 8, 0, 1, 0, 1)
    local function wood(point, x, y, l, r, tp, b)
        local w = Tex(f, "OVERLAY", ACH .. "UI-Achievement-WoodBorder-Corner", l, r, tp, b); w:SetSize(64, 64); w:SetPoint(point, x, y)
    end
    wood("TOPLEFT", 4, -2, 0, 1, 0, 1); wood("TOPRIGHT", -4, -2, 1, 0, 0, 1)
    wood("BOTTOMLEFT", 4, 3, 0, 1, 1, 0); wood("BOTTOMRIGHT", -4, 3, 1, 0, 1, 0)

    -- Header with title and the "points" plate (total rep still available).
    local header = CreateFrame("Frame", nil, f)
    header:SetSize(726, 106)
    header:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 26, -38)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() f:StartMoving() end)
    header:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)
    local H = ACH .. "UI-Achievement-Header"
    local hl = Tex(header, "BACKGROUND", H, 0, 1, 0, 0.4140625); hl:SetSize(512, 106); hl:SetPoint("BOTTOMLEFT")
    local hr = Tex(header, "BACKGROUND", H, 0, 0.419921875, 0.4140625, 0.8046875); hr:SetSize(215, 100); hr:SetPoint("BOTTOMLEFT", hl, "BOTTOMRIGHT", 0, -6)
    local plate = Tex(header, "BORDER", H, 0.419921875, 0.6796875, 0.4140625, 0.56640625); plate:SetSize(133, 39); plate:SetPoint("BOTTOM", 20, 16)
    header.Title = FS(header, "BORDER", "GameFontNormalSmall")
    header.Title:SetPoint("TOP", plate, "TOP", 0, 12)
    header.Title:SetText("Reputation Quests")
    header.Points = FS(header, "ARTWORK", "GameFontHighlight")
    header.Points:SetPoint("TOP", plate, "TOP", 0, -13)
    local shield = Tex(header, "ARTWORK", ACH .. "UI-Achievement-TinyShield", 0, 0.625, 0, 0.625)
    shield:SetSize(20, 20)
    shield:SetPoint("LEFT", header.Points, "RIGHT", 3, -1)
    header:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Reputation Quests", 1, 1, 1)
        GameTooltip:AddLine("Total reputation still available from quests you haven't done.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    header:SetScript("OnLeave", GameTooltip_Hide)
    f.Header = header

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT")

    -- Left: categories (Summary + factions).
    local catBG = Tex(f, "ARTWORK", ACH .. "UI-Achievement-Parchment", 0, 0.5, 0, 1)
    catBG:SetWidth(195)
    catBG:SetPoint("TOPLEFT", 25, -23)
    catBG:SetPoint("BOTTOMLEFT", 25, 23)
    local cats = CreateFrame("Frame", nil, f)
    cats:SetPoint("TOPLEFT", 21, -19)
    cats:SetPoint("BOTTOMLEFT", 21, 20)
    cats:SetWidth(CAT_WIDTH)
    GoldBorder(cats)
    local catScroll = CreateFrame("ScrollFrame", nil, cats, "ScrollFrameTemplate")
    catScroll:SetPoint("TOPLEFT", 0, -5)
    catScroll:SetPoint("BOTTOMRIGHT", 0, 5)
    if catScroll.ScrollBar then
        catScroll.ScrollBar:ClearAllPoints()
        catScroll.ScrollBar:SetPoint("TOPLEFT", cats, "TOPRIGHT", 6, -8)
        catScroll.ScrollBar:SetPoint("BOTTOMLEFT", cats, "BOTTOMRIGHT", 6, 6)
    end
    local catContent = CreateFrame("Frame", nil, catScroll)
    catContent:SetSize(CAT_WIDTH, 10)
    catScroll:SetScrollChild(catContent)
    f.catContent, f.catButtons = catContent, {}

    -- Top strip: title of the current view + filters.
    local strip = CreateFrame("Frame", nil, f)
    strip:SetPoint("TOPLEFT", cats, "TOPRIGHT", 23, 0)
    strip:SetPoint("TOPRIGHT", f, "TOPRIGHT", -23, -19)
    strip:SetHeight(34)
    f.Strip = strip

    strip.Title = FS(strip, "ARTWORK", "GameFontNormal")
    strip.Title:SetPoint("LEFT", 6, 0)
    strip.Title:SetJustifyH("LEFT")
    strip.Title:SetWidth(130)
    strip.Title:SetWordWrap(false)

    local search = CreateFrame("EditBox", nil, strip, "SearchBoxTemplate")
    search:SetSize(120, 20)
    search:SetPoint("RIGHT", -4, 0)
    search:HookScript("OnTextChanged", function(self)
        searchText = (self:GetText() or ""):lower()
        UI.RefreshList()
    end)
    strip.Search = search

    local sortDD = CreateFrame("DropdownButton", nil, strip, "WowStyle1DropdownTemplate")
    sortDD:SetWidth(118)
    sortDD:SetPoint("RIGHT", search, "LEFT", -10, 0)
    SetupSortMenu(sortDD)
    strip.Sort = sortDD

    local routeDD = CreateFrame("DropdownButton", nil, strip, "WowStyle1DropdownTemplate")
    routeDD:SetWidth(170)
    routeDD:SetPoint("RIGHT", -4, 0)
    routeDD:SetupMenu(function(_, root)
        root:CreateRadio("All factions", function() return ns.db.routeFaction == nil end,
            function() ns.db.routeFaction = nil; UI.RefreshList() end)
        root:CreateDivider()
        for _, sm in ipairs(summaries or {}) do
            if sm.left > 0 then
                local fid = sm.factionID
                root:CreateRadio(("%s |cff999999(%s)|r"):format(sm.name, ns.FormatRep(sm.remaining)),
                    function() return ns.db.routeFaction == fid end,
                    function() ns.db.routeFaction = fid; UI.RefreshList() end)
            end
        end
        if root.SetScrollMode then root:SetScrollMode(400) end
    end)
    if routeDD.SetSelectionText then
        routeDD:SetSelectionText(function()
            return ns.db.routeFaction and (ns.FactionName(ns.db.routeFaction) or "?") or "All factions"
        end)
    end
    strip.Route = routeDD

    local filterDD = CreateFrame("DropdownButton", nil, strip, "WowStyle1FilterDropdownTemplate")
    filterDD:SetPoint("RIGHT", sortDD, "LEFT", -8, 0)
    SetupFilterMenu(filterDD)
    strip.Filter = filterDD

    -- Right: the list area.
    local pane = CreateFrame("Frame", nil, f)
    pane:SetPoint("TOPLEFT", cats, "TOPRIGHT", 22, -36)
    pane:SetPoint("BOTTOMLEFT", cats, "BOTTOMRIGHT", 22, 0)
    pane:SetWidth(504)
    local pbg = Tex(pane, "BACKGROUND", ACH .. "UI-Achievement-AchievementBackground", 0, 1, 0, 0.5)
    pbg:SetPoint("TOPLEFT", 3, -3)
    pbg:SetPoint("BOTTOMRIGHT", -3, 3)
    local dim = pane:CreateTexture(nil, "ARTWORK")
    dim:SetAllPoints(pbg)
    dim:SetColorTexture(0, 0, 0, 0.75)
    GoldBorder(pane)
    local scroll = CreateFrame("ScrollFrame", nil, pane, "ScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", -4, 5)
    if scroll.ScrollBar then
        scroll.ScrollBar:ClearAllPoints()
        scroll.ScrollBar:SetPoint("TOPLEFT", pane, "TOPRIGHT", 6, -8)
        scroll.ScrollBar:SetPoint("BOTTOMLEFT", pane, "BOTTOMRIGHT", 6, 6)
    end
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(494, 10)
    scroll:SetScrollChild(content)
    f.Scroll, f.Content = scroll, content
    f.rows, f.bars = {}, {}

    f.Message = FS(content, "OVERLAY", "GameFontHighlight")
    f.Message:SetPoint("TOP", 0, -60)
    f.Message:SetWidth(440)

    -- Bottom tabs.
    f.Tab1 = CreateTab(f, "Character", 1, function() UI.SetMode("character") end)
    f.Tab1:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 17, 3)
    f.Tab2 = CreateTab(f, "Account", 2, function() UI.SetMode("account") end)
    f.Tab2:SetPoint("LEFT", f.Tab1, "RIGHT", -5, 0)

    f:SetScript("OnShow", function()
        local snd = SOUNDKIT.ACHIEVEMENT_MENU_OPEN or SOUNDKIT.IG_CHARACTER_INFO_OPEN
        if snd then PlaySound(snd) end
        UI.Refresh()
    end)
    f:SetScript("OnHide", function()
        local snd = SOUNDKIT.ACHIEVEMENT_MENU_CLOSE or SOUNDKIT.IG_CHARACTER_INFO_CLOSE
        if snd then PlaySound(snd) end
    end)
    f:RegisterEvent("QUEST_ACCEPTED")
    f:RegisterEvent("QUEST_REMOVED")
    f:RegisterEvent("UPDATE_FACTION")
    f:SetScript("OnEvent", function(self)
        if self:IsShown() and not self.pending then
            self.pending = true
            C_Timer.After(0.3, function() self.pending = nil; if self:IsShown() then UI.Refresh() end end)
        end
    end)
    return f
end

---------------------------------------------------------------------------
-- Categories (left)
---------------------------------------------------------------------------

local function CategoryButton(i)
    local b = frame.catButtons[i]
    if b then return b end
    b = CreateFrame("Button", nil, frame.catContent)
    b:SetSize(CAT_WIDTH - 10, 24)
    b.Background = Tex(b, "BACKGROUND", ACH .. "UI-Achievement-Category-Background", 0, 0.6640625, 0, 1)
    b.Background:SetPoint("TOPLEFT")
    b.Background:SetPoint("TOPRIGHT")
    b.Background:SetHeight(32)
    b.Label = FS(b, "ARTWORK", "GameFontNormalLeftBottom", "GameFontNormal")
    b.Label:SetPoint("BOTTOMLEFT", 16, 4)
    b.Label:SetPoint("TOPRIGHT", -8, -4)
    b.Label:SetJustifyH("LEFT")
    b.Label:SetWordWrap(false)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(ACH .. "UI-Achievement-Category-Highlight")
    hl:SetTexCoord(0, 0.6640625, 0, 1)
    hl:SetBlendMode("ADD")
    hl:SetPoint("TOPLEFT")
    hl:SetPoint("BOTTOMRIGHT", -1, -7)
    b:SetScript("OnClick", function(self)
        selected = self.key
        wipe(expanded)
        frame.Scroll:SetVerticalScroll(0)
        UI.Refresh()
    end)
    b:SetScript("OnEnter", function(self)
        if not self.summary then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.summary.name, 1, 1, 1)
        GameTooltip:AddLine(("%d of %d quests done"):format(self.summary.done, self.summary.count), nil, nil, nil)
        if self.summary.left > 0 then
            GameTooltip:AddLine(ns.FormatRep(self.summary.remaining) .. (" from %d quests left"):format(self.summary.left), 0.1, 1, 0.1)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    frame.catButtons[i] = b
    return b
end


local function RefreshCategories()
    local list = { { key = "summary", name = "Summary" }, { key = "route", name = "Where to go" } }
    for _, s in ipairs(summaries) do
        list[#list + 1] = { key = s.factionID, name = s.name, summary = s }
    end
    local y = 0
    for i, entry in ipairs(list) do
        local b = CategoryButton(i)
        b.key, b.summary = entry.key, entry.summary
        b.Label:SetText(entry.name)
        local isSel = (selected == entry.key)
        b.Background:SetVertexColor(isSel and 1 or 0.6, isSel and 1 or 0.6, isSel and 1 or 0.6)
        if isSel then b:LockHighlight() else b:UnlockHighlight() end
        local done = entry.summary and entry.summary.left == 0
        b.Label:SetTextColor(done and 0.6 or 1, done and 0.6 or 0.82, done and 0.6 or 0)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 5, -y)
        b:Show()
        y = y + 24
    end
    for i = #list + 1, #frame.catButtons do frame.catButtons[i]:Hide() end
    frame.catContent:SetHeight(math.max(10, y))
end

---------------------------------------------------------------------------
-- Faction progress bars (summary page and top of a faction's list)
---------------------------------------------------------------------------

local function ProgressBar(i)
    local bar = frame.bars[i]
    if bar then return bar end
    bar = CreateFrame("StatusBar", nil, frame.Content)
    bar:SetSize(470, 21)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:GetStatusBarTexture():SetDrawLayer("BORDER")
    local fill = bar:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(0, 0, 0, 0.5)
    local H = ACH .. "UI-Achievement-Header"
    local L = Tex(bar, "OVERLAY", H, 0.423828125, 0.486, 0.56640625, 0.75); L:SetSize(32, 48); L:SetPoint("TOPLEFT", -15, 16)
    local R = Tex(bar, "OVERLAY", H, 0.486, 0.423828125, 0.56640625, 0.75); R:SetSize(32, 48); R:SetPoint("TOPRIGHT", 15, 16)
    local M = Tex(bar, "OVERLAY", H, 0.889224609375, 0.486, 0.56640625, 0.75); M:SetPoint("TOPLEFT", L, "TOPRIGHT"); M:SetPoint("BOTTOMRIGHT", R, "BOTTOMLEFT")
    bar.Label = FS(bar, "OVERLAY", "GameFontNormal")
    bar.Label:SetPoint("LEFT", 6, 4)
    bar.Text = FS(bar, "OVERLAY", "GameFontHighlight")
    bar.Text:SetPoint("RIGHT", -5, 3)
    bar:EnableMouse(true)
    bar:SetScript("OnMouseUp", function(self)
        if self.factionID then
            selected = self.factionID
            frame.Scroll:SetVerticalScroll(0)
            UI.Refresh()
        end
    end)
    bar:SetScript("OnEnter", function(self)
        if not self.tooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for n, line in ipairs(self.tooltip) do
            if n == 1 then GameTooltip:SetText(line, 1, 1, 1) else GameTooltip:AddLine(line, nil, nil, nil, true) end
        end
        GameTooltip:Show()
    end)
    bar:SetScript("OnLeave", GameTooltip_Hide)
    frame.bars[i] = bar
    return bar
end

-- Fills a bar for a faction summary. Returns the bar.
local function SetupFactionBar(bar, s, clickable)
    local st = Data.Standing(s.factionID)
    bar.factionID = clickable and s.factionID or nil
    bar.Label:SetText(s.name)
    local tip = { s.name }
    if st then
        local r, g, b = StandingColor(st.reaction)
        bar:SetStatusBarColor(r, g, b)
        local range = math.max(1, st.max - st.min)
        bar:SetMinMaxValues(0, range)
        bar:SetValue(math.max(0, st.value - st.min))
        tip[#tip + 1] = ("%s  %s / %s"):format(Data.StandingLabel(st.reaction),
            BreakUpLargeNumbers(st.value - st.min), BreakUpLargeNumbers(range))
    else
        bar:SetStatusBarColor(0.4, 0.4, 0.4)
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(0)
        tip[#tip + 1] = "You haven't met this faction yet."
    end
    local right
    if s.left > 0 then
        right = ("%s rep · %d quest%s"):format(ns.FormatRep(s.remaining), s.left, s.left == 1 and "" or "s")
        tip[#tip + 1] = Color(("%s still to gain from %d quests (%d of %d done)."):format(ns.FormatRep(s.remaining), s.left, s.done, s.count), 0.1, 1, 0.1)
        if st and mode == "character" then
            local reaction, into, size = Data.Project(st.value + s.remaining)
            tip[#tip + 1] = ("Doing all of them reaches %s (%s / %s)."):format(Data.StandingLabel(reaction),
                BreakUpLargeNumbers(math.floor(into)), BreakUpLargeNumbers(size))
        end
    else
        right = Color("All done", 0.6, 0.6, 0.6)
        tip[#tip + 1] = ("All %d quests done."):format(s.count)
    end
    if clickable then right = right .. "  ›" end
    bar.Text:SetText(right)
    bar.tooltip = tip
    return bar
end

---------------------------------------------------------------------------
-- Quest rows
---------------------------------------------------------------------------

local function SmallButton(parent, text, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetText(text)
    b:SetSize(math.max(50, (b:GetFontString() and b:GetFontString():GetStringWidth() or 30) + 20), 18)
    b:SetScript("OnClick", onClick)
    return b
end

local function QuestRow(i)
    local row = frame.rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, frame.Content, "TooltipBorderBackdropTemplate")
    row:SetWidth(474)
    row.Background = Tex(row, "BACKGROUND", ACH .. "UI-Achievement-Parchment-Horizontal")
    row.Background:SetPoint("TOPLEFT", 3, -3)
    row.Background:SetPoint("BOTTOMRIGHT", -3, 3)
    row.TitleBar = Tex(row, "ARTWORK", ACH .. "UI-Achievement-Borders")
    row.TitleBar:SetHeight(24)
    row.TitleBar:SetPoint("TOPLEFT", 5, -4)
    row.TitleBar:SetPoint("TOPRIGHT", -5, -4)
    row.TitleBar:SetAlpha(0.8)

    row.Icon = row:CreateTexture(nil, "OVERLAY")
    row.Icon:SetSize(30, 30)
    row.Icon:SetPoint("TOPLEFT", 14, -16)

    row.Label = FS(row, "OVERLAY", "GameFontHighlightMedium", "GameFontHighlight")
    row.Label:SetPoint("TOP", row.TitleBar, "TOP", -10, -3)
    row.Label:SetWidth(330)
    row.Label:SetWordWrap(false)

    row.Description = FS(row, "OVERLAY", "AchievementDescriptionFont", "GameFontHighlightSmall")
    row.Description:SetPoint("TOP", -10, -30)
    row.Description:SetWidth(330)

    row.Shield = CreateFrame("Frame", nil, row)
    row.Shield:SetSize(56, 56)
    row.Shield:SetPoint("TOPRIGHT", -6, 0)
    row.Shield.Icon = Tex(row.Shield, "BACKGROUND", ACH .. "UI-Achievement-Shields", 0, .5, 0, .5)
    row.Shield.Icon:SetSize(58, 56)
    row.Shield.Icon:SetPoint("TOPRIGHT", 0, -5)
    row.Shield.Points = FS(row.Shield, "OVERLAY", "AchievementPointsFont", "GameFontHighlightLarge")
    row.Shield.Points:SetSize(46, 16)
    row.Shield.Points:SetPoint("TOPRIGHT", -6, -22)
    row.More = FS(row, "OVERLAY", "GameFontNormalSmall")
    row.More:SetPoint("TOP", row.Shield, "BOTTOM", 0, 6)

    row.PlusMinus = Tex(row, "OVERLAY", ACH .. "UI-Achievement-PlusMinus", 0, .5, 0, .25)
    row.PlusMinus:SetSize(15, 15)
    row.PlusMinus:SetPoint("TOPLEFT", 52, -9)

    row.lines, row.buttons = {}, {}
    row:SetScript("OnClick", function(self)
        expanded[self.info.id] = not expanded[self.info.id] or nil
        UI.RefreshList()
    end)
    row:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.info.name, 1, 1, 1)
        GameTooltip:AddLine("Reputation:", 1, 0.82, 0)
        for _, r in ipairs(self.info.rep) do
            local name = ns.FactionName(r.factionID)
            if name then GameTooltip:AddDoubleLine(name, ns.FormatRep(r.amount, true), 1, 1, 1, r.amount > 0 and 0.1 or 1, r.amount > 0 and 1 or 0.2, 0.1) end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(expanded[self.info.id] and "Click to collapse" or "Click for the quest chain and location", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    frame.rows[i] = row
    return row
end

local function RowLine(row, n)
    local fs = row.lines[n]
    if not fs then
        fs = FS(row, "OVERLAY", "AchievementCriteriaFont", "GameFontHighlightSmall")
        fs:SetJustifyH("LEFT")
        fs:SetWidth(310)
        fs.icon = row:CreateTexture(nil, "OVERLAY")
        fs.icon:SetSize(14, 14)
        fs.icon:SetPoint("RIGHT", fs, "LEFT", -4, 0)
        row.lines[n] = fs
    end
    return fs
end

local function RowButton(row, n)
    local b = row.buttons[n]
    if not b then
        b = SmallButton(row, "", nil)
        row.buttons[n] = b
    end
    return b
end

local function StyleRow(row, done, faded)
    local saturate = done
    row.Background:SetTexture(ACH .. (saturate and "UI-Achievement-Parchment-Horizontal" or "UI-Achievement-Parchment-Horizontal-Desaturated"))
    if saturate then
        row.TitleBar:SetTexCoord(0, 1, 0.66015625, 0.73828125)
        row:SetBackdropBorderColor(RED_BORDER[1], RED_BORDER[2], RED_BORDER[3])
        row.Shield.Icon:SetTexCoord(0, .5, 0, .5)
        row.Shield.Points:SetVertexColor(1, 1, 1)
        row.Label:SetVertexColor(1, 1, 1)
        row.Description:SetTextColor(0, 0, 0, 1)
        row.Description:SetShadowOffset(0, 0)
    else
        row.TitleBar:SetTexCoord(0, 1, 0.91796875, 0.99609375)
        row:SetBackdropBorderColor(0.5, 0.5, 0.5)
        row.Shield.Icon:SetTexCoord(.5, 1, 0, .5)
        row.Shield.Points:SetVertexColor(faded and 0.65 or 1, faded and 0.65 or 1, faded and 0.65 or 1)
        row.Label:SetVertexColor(faded and 0.65 or 1, faded and 0.65 or 1, faded and 0.65 or 1)
        row.Description:SetTextColor(1, 1, 1, 1)
        row.Description:SetShadowOffset(1, -1)
    end
end

local function StepLine(row, n, y, id, isSelf)
    local q = Data.Get(id)
    local status = Data.StepStatus(id, profile)
    local fs = RowLine(row, n)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", 74, -y)
    local name = q and q.name or ("Quest " .. id)
    if isSelf then name = Color(name, 1, 0.82, 0) end
    local level = q and q.questLevel and ("[" .. q.questLevel .. "] ") or ""
    fs:SetText(level .. name .. "  " .. StatusText(q or { id = id }, status))
    SetStatusIcon(fs.icon, status, q and q.repeatable)
    fs:Show(); fs.icon:Show()
    return status, q
end

local function FillExpanded(row, info, factionID)
    local n, b, y = 0, 0, ROW_HEIGHT - 4
    local function line(text, indent)
        n = n + 1
        local fs = RowLine(row, n)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", indent or 60, -y)
        fs:SetText(text)
        fs.icon:Hide()
        fs:Show()
        local lineY = y
        y = y + math.max(14, fs:GetStringHeight()) + 3
        return fs, lineY
    end
    local function pinButton(lineY, giver, title)
        if not Data.CanPin(giver) then return end
        b = b + 1
        local btn = RowButton(row, b)
        btn:SetText("Map pin")
        btn:SetWidth(70)
        btn:ClearAllPoints()
        btn:SetPoint("TOPRIGHT", row, "TOPRIGHT", -12, -lineY + 2)
        btn:SetScript("OnClick", function() Data.SetPin(giver, title) end)
        btn:Show()
    end

    -- Quest chain.
    local chain = Data.Chain(info.id, profile)
    if #chain > 1 then
        local doneCount = 0
        for _, id in ipairs(chain) do if profile.IsDone(id) then doneCount = doneCount + 1 end end
        line(Color(("Quest chain (%d/%d done)"):format(doneCount, #chain), 1, 0.82, 0))
        for _, id in ipairs(chain) do
            n = n + 1
            local status, q = StepLine(row, n, y, id, id == info.id)
            if q and (status == "available" or status == "level") and id ~= info.id then
                pinButton(y, Data.Giver(q), q.name)
            end
            y = y + 17
        end
        y = y + 4
    end

    -- Where this quest starts.
    local g = Data.Giver(info)
    if g then
        local where = g.areaID and Data.AreaName(g.areaID)
        local text
        if g.kind == "item" then
            text = ("Starts from item: %s"):format(g.name or "?")
        else
            text = ("Starts at: %s"):format(g.name or "?")
            if where then text = text .. (" — %s"):format(where) end
            if g.x then text = text .. (" (%.1f, %.1f)"):format(g.x, g.y) end
        end
        local _, lineY = line(Color(text, 1, 1, 1))
        pinButton(lineY, g, info.name)
    end

    -- Other factions.
    local others = {}
    for _, r in ipairs(info.rep) do
        if r.factionID ~= factionID and ns.FactionName(r.factionID) then
            others[#others + 1] = ns.FormatRep(r.amount) .. " " .. ns.FactionName(r.factionID)
        end
    end
    if #others > 0 then line("Also rewards: " .. table.concat(others, ", ")) end

    -- Characters (Account tab).
    if mode == "account" and profile.Characters then
        local parts = {}
        for _, e in ipairs(profile.Characters(info)) do
            local c = e.char
            local cc = c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]
            local name = cc and ("|c" .. cc.colorStr .. c.name .. "|r") or c.name
            parts[#parts + 1] = name .. (e.done and " |cff19ff19✓|r" or " |cff999999–|r")
        end
        if #parts > 0 then line("Characters: " .. table.concat(parts, ", ")) end
    end

    -- Wowhead link.
    b = b + 1
    local wh = RowButton(row, b)
    wh:SetText("Wowhead link")
    wh:SetWidth(100)
    wh:ClearAllPoints()
    wh:SetPoint("TOPLEFT", 60, -(y + 2))
    wh:SetScript("OnClick", function() StaticPopup_Show("REPQUESTS_LINK", nil, nil, WOWHEAD .. info.id) end)
    wh:Show()
    y = y + 26

    for i = n + 1, #row.lines do row.lines[i]:Hide(); row.lines[i].icon:Hide() end
    for i = b + 1, #row.buttons do row.buttons[i]:Hide() end
    return y + 6
end

local function SetupRow(row, info, factionID)
    row.info = info
    local status = profile.Status(info)
    local done = status == "done"
    StyleRow(row, done, status ~= "available" and status ~= "complete" and status ~= "active")
    SetStatusIcon(row.Icon, status, info.repeatable)

    row.Label:SetText(info.name)
    local zone = Data.ZoneText(info)
    local parts = {}
    if info.questLevel then parts[#parts + 1] = "Level " .. info.questLevel end
    if zone then parts[#parts + 1] = zone end
    local desc = table.concat(parts, " · ")
    row.Description:SetText(desc .. "\n" .. StatusText(info, status))

    local amount = Data.RepFor(info, factionID)
    row.Shield.Points:SetText((ns.FormatRep(amount):gsub("^%+", "")))
    local extra = #info.rep - 1
    row.More:SetText(extra > 0 and ("+%d more"):format(extra) or "")

    local isOpen = expanded[info.id]
    row.PlusMinus:SetTexCoord(isOpen and .5 or 0, isOpen and 1 or .5, 0, .25)
    local height = ROW_HEIGHT
    if isOpen then
        height = FillExpanded(row, info, factionID)
    else
        for _, fs in ipairs(row.lines) do fs:Hide(); fs.icon:Hide() end
        for _, btn in ipairs(row.buttons) do btn:Hide() end
    end
    row:SetHeight(height)
    row.Background:SetTexCoord(0, 1, math.max(0, 1 - (height / 256)), 1)
    row:Show()
    return height
end

---------------------------------------------------------------------------
-- Views
---------------------------------------------------------------------------

local SORTS = {
    rep = { label = "Sort: Rep", fn = function(a, b, fid)
        local ra, rb = Data.RepFor(a, fid), Data.RepFor(b, fid)
        if ra ~= rb then return ra > rb end
        return a.name < b.name
    end },
    level = { label = "Sort: Level", fn = function(a, b)
        local la, lb = tonumber(a.questLevel) or 0, tonumber(b.questLevel) or 0
        if la ~= lb then return la < lb end
        return a.name < b.name
    end },
    name = { label = "Sort: Name", fn = function(a, b) return a.name < b.name end },
    zone = { label = "Sort: Zone", fn = function(a, b)
        local za, zb = Data.ZoneText(a) or "~", Data.ZoneText(b) or "~"
        if za ~= zb then return za < zb end
        return a.name < b.name
    end },
}

local function HideContent()
    for _, r in ipairs(frame.rows) do r:Hide() end
    for _, r in ipairs(frame.routeRows or {}) do r:Hide() end
    for _, b in ipairs(frame.bars) do b:Hide() end
    for _, h in ipairs(frame.headers or {}) do h:Hide() end
    frame.Message:Hide()
end

local function ShowMessage(text)
    HideContent()
    frame.Message:SetText(text)
    frame.Message:Show()
    frame.Content:SetHeight(200)
end

-- Faction summary with the current filters applied.
local function FilteredSummary(factionID)
    local s = { factionID = factionID, name = ns.FactionName(factionID), done = 0, remaining = 0, count = 0, left = 0 }
    for _, info in ipairs(Data.FactionQuests(factionID, profile)) do
        local status = profile.Status(info)
        if PassesFilters(info, status, true) then
            s.count = s.count + 1
            if status == "done" then
                s.done = s.done + 1
            elseif not info.repeatable then
                s.left = s.left + 1
                s.remaining = s.remaining + Data.RepFor(info, factionID)
            end
        end
    end
    return s
end

-- "Filtered: ..." line at the top of the list. Returns where content starts.
local function ShowFilterInfo()
    local text = FilterSummaryText()
    if not frame.FilterInfo then
        frame.FilterInfo = FS(frame.Content, "OVERLAY", "GameFontNormalSmall")
        frame.FilterInfo:SetPoint("TOPLEFT", 12, -8)
        frame.FilterInfo:SetWidth(470)
        frame.FilterInfo:SetJustifyH("LEFT")
        frame.FilterInfo:SetWordWrap(false)
    end
    frame.FilterInfo:SetText(text or "")
    frame.FilterInfo:SetShown(text ~= nil)
    return text and 44 or 28
end

local function ZoneHeader(i)
    frame.headers = frame.headers or {}
    local h = frame.headers[i]
    if h then return h end
    h = CreateFrame("Frame", nil, frame.Content)
    h:SetSize(440, 20)
    local tex = Tex(h, "BACKGROUND", ACH .. "UI-Achievement-RecentHeader", 0, 1, 0, 0.71875)
    tex:SetPoint("TOPLEFT", -20, 0)
    tex:SetPoint("BOTTOMRIGHT", 20, 0)
    h.Title = FS(h, "ARTWORK", "GameFontNormal")
    h.Title:SetPoint("CENTER")
    frame.headers[i] = h
    return h
end

local function ShowSummary()
    HideContent()
    frame.Strip.Title:SetText(mode == "account" and "Summary — all characters" or "Summary")
    local sorted = {}
    for _, s in ipairs(summaries) do sorted[#sorted + 1] = s end
    table.sort(sorted, function(a, b)
        if (a.left > 0) ~= (b.left > 0) then return a.left > 0 end
        if a.remaining ~= b.remaining then return a.remaining > b.remaining end
        return a.name < b.name
    end)
    local y = ShowFilterInfo()
    for i, s in ipairs(sorted) do
        local bar = SetupFactionBar(ProgressBar(i), s, true)
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", 12, -y)
        bar:Show()
        y = y + 34
    end
    frame.Content:SetHeight(y + 10)
    if #sorted == 0 then
        frame.Message:SetText(FiltersAreDefault() and "No reputation quests found for this character." or "No quests match your filters.")
        frame.Message:Show()
    end
end

local function ShowFaction(factionID)
    HideContent()
    local s
    for _, x in ipairs(summaries) do if x.factionID == factionID then s = x end end
    frame.Strip.Title:SetText(ns.FactionName(factionID) or "")
    local top = ShowFilterInfo()
    if not s then
        s = FilteredSummary(factionID)
    end
    local bar = SetupFactionBar(ProgressBar(1), s, false)
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", 12, -top)
    bar:Show()

    local list = {}
    for _, info in ipairs(Data.FactionQuests(factionID, profile)) do
        local status = profile.Status(info)
        if PassesFilters(info, status) and (searchText == "" or info.name:lower():find(searchText, 1, true)) then
            info._done = status == "done"
            info._zone = ZoneOf(info)
            list[#list + 1] = info
        end
    end
    local sort = SORTS[ns.db.sort] or SORTS.rep
    local group = ns.db.groupByZone
    table.sort(list, function(a, b)
        if group and a._zone ~= b._zone then
            if a._zone == "Other" then return false end
            if b._zone == "Other" then return true end
            return a._zone < b._zone
        end
        if a._done ~= b._done then return not a._done end
        return sort.fn(a, b, factionID)
    end)

    local y = top + 36
    local nHeaders, lastZone = 0, nil
    local zoneCounts = {}
    if group then for _, info in ipairs(list) do zoneCounts[info._zone] = (zoneCounts[info._zone] or 0) + 1 end end
    for i, info in ipairs(list) do
        if group and info._zone ~= lastZone then
            lastZone = info._zone
            nHeaders = nHeaders + 1
            local h = ZoneHeader(nHeaders)
            h.Title:SetText(("%s |cffffffff(%d)|r"):format(lastZone, zoneCounts[lastZone]))
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", 26, -(y + 4))
            h:Show()
            y = y + 28
        end
        local row = QuestRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 6, -y)
        y = y + SetupRow(row, info, factionID) + 2
    end
    for i = #list + 1, #frame.rows do frame.rows[i]:Hide() end
    if #list == 0 then
        local msg = "Nothing left to do here."
        if searchText ~= "" then msg = "No quests match your search."
        elseif not FiltersAreDefault() then msg = "No quests match your filters." end
        frame.Message:SetText(msg)
        frame.Message:Show()
        y = y + 80
    end
    frame.Content:SetHeight(y + 10)
end

---------------------------------------------------------------------------
-- Where to go: zones ranked by reputation still available there
---------------------------------------------------------------------------

local routeExpanded = {}   -- [zoneName] = true

-- Reputation a quest counts for in the route: one faction, or all positive rep.
local function RouteAmount(info)
    local fid = ns.db.routeFaction
    if fid then return Data.RepFor(info, fid) end
    local total = 0
    for _, r in ipairs(info.rep) do
        if r.amount > 0 and ns.FactionName(r.factionID) then total = total + r.amount end
    end
    return total
end

local function ComputeRoute()
    local zones, list, seen = {}, {}, {}
    local factions = ns.db.routeFaction and { ns.db.routeFaction } or Data.factions
    for _, fid in ipairs(factions) do
        for _, info in ipairs(Data.FactionQuests(fid, profile)) do
            if not seen[info.id] then
                seen[info.id] = true
                local status = profile.Status(info)
                local amount = RouteAmount(info)
                if status ~= "done" and not info.repeatable and amount > 0 and PassesFilters(info, status) then
                    local g = Data.Giver(info)
                    local name = (g and g.areaID and Data.AreaName(g.areaID)) or ZoneOf(info)
                    local z = zones[name]
                    if not z then
                        z = { name = name, rep = 0, count = 0, ready = 0, quests = {} }
                        zones[name] = z
                        list[#list + 1] = z
                    end
                    z.rep = z.rep + amount
                    z.count = z.count + 1
                    if status == "available" or status == "active" or status == "complete" then z.ready = z.ready + 1 end
                    local lvl = QuestLevel(info)
                    if lvl > 0 then
                        z.minL = math.min(z.minL or lvl, lvl)
                        z.maxL = math.max(z.maxL or lvl, lvl)
                    end
                    z.quests[#z.quests + 1] = { info = info, status = status, amount = amount, giver = g }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.rep ~= b.rep then return a.rep > b.rep end
        return a.count > b.count
    end)
    return list
end

-- Groups a zone's quests by quest givers standing close together.
local function Hubs(z)
    local hubs, loose = {}, nil
    for _, e in ipairs(z.quests) do
        local g = e.giver
        local hub
        if g and g.x then
            for _, h in ipairs(hubs) do
                if h.x and h.areaID == g.areaID and (h.x - g.x) ^ 2 + (h.y - g.y) ^ 2 <= 36 then hub = h break end
            end
            if not hub then
                hub = { x = g.x, y = g.y, areaID = g.areaID, rep = 0, quests = {}, names = {} }
                hubs[#hubs + 1] = hub
            end
        else
            loose = loose or { rep = 0, quests = {}, names = {} }
            hub = loose
        end
        hub.rep = hub.rep + e.amount
        hub.quests[#hub.quests + 1] = e
        if g and g.name then hub.names[g.name] = (hub.names[g.name] or 0) + 1 end
    end
    for _, h in ipairs(hubs) do
        local best, n = nil, 0
        for name, c in pairs(h.names) do if c > n then best, n = name, c end end
        h.name = best
    end
    table.sort(hubs, function(a, b) return a.rep > b.rep end)
    if loose then loose.name = "Elsewhere (starts from an item or an unknown spot)"; hubs[#hubs + 1] = loose end
    for _, h in ipairs(hubs) do
        table.sort(h.quests, function(a, b)
            if a.amount ~= b.amount then return a.amount > b.amount end
            return a.info.name < b.info.name
        end)
    end
    return hubs
end

local function RouteRow(i)
    frame.routeRows = frame.routeRows or {}
    local row = frame.routeRows[i]
    if row then return row end
    row = CreateFrame("Button", nil, frame.Content, "TooltipBorderBackdropTemplate")
    row:SetWidth(474)
    row:SetBackdropBorderColor(RED_BORDER[1], RED_BORDER[2], RED_BORDER[3])
    row.Background = Tex(row, "BACKGROUND", ACH .. "UI-Achievement-Parchment-Horizontal")
    row.Background:SetPoint("TOPLEFT", 3, -3)
    row.Background:SetPoint("BOTTOMRIGHT", -3, 3)
    row.TitleBar = Tex(row, "ARTWORK", ACH .. "UI-Achievement-Borders", 0, 1, 0.66015625, 0.73828125)
    row.TitleBar:SetHeight(24)
    row.TitleBar:SetPoint("TOPLEFT", 5, -4)
    row.TitleBar:SetPoint("TOPRIGHT", -5, -4)
    row.TitleBar:SetAlpha(0.8)
    row.Rank = FS(row, "OVERLAY", "GameFontNormalHuge", "GameFontNormalLarge")
    row.Rank:SetPoint("TOPLEFT", 12, -20)
    row.Rank:SetWidth(36)
    row.Label = FS(row, "OVERLAY", "GameFontHighlightMedium", "GameFontHighlight")
    row.Label:SetPoint("TOP", row.TitleBar, "TOP", -10, -3)
    row.Label:SetWidth(330)
    row.Label:SetWordWrap(false)
    row.Description = FS(row, "OVERLAY", "AchievementDescriptionFont", "GameFontHighlightSmall")
    row.Description:SetPoint("TOP", -10, -30)
    row.Description:SetWidth(330)
    row.Description:SetTextColor(0, 0, 0, 1)
    row.Description:SetShadowOffset(0, 0)
    row.Shield = CreateFrame("Frame", nil, row)
    row.Shield:SetSize(56, 56)
    row.Shield:SetPoint("TOPRIGHT", -6, 0)
    row.Shield.Icon = Tex(row.Shield, "BACKGROUND", ACH .. "UI-Achievement-Shields", 0, .5, 0, .5)
    row.Shield.Icon:SetSize(58, 56)
    row.Shield.Icon:SetPoint("TOPRIGHT", 0, -5)
    row.Shield.Points = FS(row.Shield, "OVERLAY", "AchievementPointsFont", "GameFontHighlightLarge")
    row.Shield.Points:SetSize(46, 16)
    row.Shield.Points:SetPoint("TOPRIGHT", -6, -22)
    row.PlusMinus = Tex(row, "OVERLAY", ACH .. "UI-Achievement-PlusMinus", 0, .5, 0, .25)
    row.PlusMinus:SetSize(15, 15)
    row.PlusMinus:SetPoint("TOPLEFT", 52, -9)
    row.lines, row.buttons = {}, {}
    row:SetScript("OnClick", function(self)
        routeExpanded[self.zone.name] = not routeExpanded[self.zone.name] or nil
        UI.RefreshList()
    end)
    frame.routeRows[i] = row
    return row
end

local function FillRouteZone(row, z)
    local n, b, y = 0, 0, ROW_HEIGHT - 4
    local function line(text, x, icon, status, repeatable)
        n = n + 1
        local fs = RowLine(row, n)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", x, -y)
        fs:SetText(text)
        if icon then SetStatusIcon(fs.icon, status, repeatable); fs.icon:Show() else fs.icon:Hide() end
        fs:Show()
        local lineY = y
        y = y + math.max(14, fs:GetStringHeight()) + 3
        return lineY
    end
    local fid = ns.db.routeFaction
    for _, h in ipairs(Hubs(z)) do
        local where = h.name or "Quest givers"
        if h.x then where = where .. (" (%.0f, %.0f)"):format(h.x, h.y) end
        local lineY = line(Color(("%s · %d quest%s · %s"):format(where, #h.quests, #h.quests == 1 and "" or "s", ns.FormatRep(h.rep)), 1, 0.82, 0), 30)
        if h.x and Data.CanPin(h) then
            b = b + 1
            local btn = RowButton(row, b)
            btn:SetText("Map pin")
            btn:SetWidth(70)
            btn:ClearAllPoints()
            btn:SetPoint("TOPRIGHT", row, "TOPRIGHT", -12, -lineY + 2)
            local hub = h
            btn:SetScript("OnClick", function() Data.SetPin(hub, hub.name) end)
            btn:Show()
        end
        for _, e in ipairs(h.quests) do
            local info = e.info
            local extra = ""
            if fid and #info.rep > 1 then extra = (" |cff999999(+%d more)|r"):format(#info.rep - 1) end
            local lvl = info.questLevel and ("[" .. info.questLevel .. "] ") or ""
            line(("%s%s  |cff19ff19%s|r%s"):format(lvl, info.name, ns.FormatRep(e.amount), extra), 62, true, e.status, info.repeatable)
        end
        y = y + 4
    end
    for i = n + 1, #row.lines do row.lines[i]:Hide(); row.lines[i].icon:Hide() end
    for i = b + 1, #row.buttons do row.buttons[i]:Hide() end
    return y + 6
end

local function ShowRoute()
    HideContent()
    frame.Strip.Title:SetText("Where to go")
    local top = ShowFilterInfo()
    local here = CurrentZoneName()
    local zones = ComputeRoute()
    local y = top - 18
    local shown = math.min(#zones, 20)
    for i = 1, shown do
        local z = zones[i]
        local row = RouteRow(i)
        row.zone = z
        row.Rank:SetText(i)
        row.Label:SetText(z.name .. (z.name == here and "  |cff19ff19(you are here)|r" or ""))
        local parts = { ("%d quest%s"):format(z.count, z.count == 1 and "" or "s") }
        if z.minL then parts[#parts + 1] = z.minL == z.maxL and ("level %d"):format(z.minL) or ("levels %d–%d"):format(z.minL, z.maxL) end
        parts[#parts + 1] = ("%d available now"):format(z.ready)
        row.Description:SetText(table.concat(parts, " · "))
        row.Shield.Points:SetText(ns.RepWhole(z.rep))
        local open = routeExpanded[z.name]
        row.PlusMinus:SetTexCoord(open and .5 or 0, open and 1 or .5, 0, .25)
        local height = ROW_HEIGHT
        if open then
            height = FillRouteZone(row, z)
        else
            for _, fs in ipairs(row.lines) do fs:Hide(); fs.icon:Hide() end
            for _, btn in ipairs(row.buttons) do btn:Hide() end
        end
        row:SetHeight(height)
        row.Background:SetTexCoord(0, 1, math.max(0, 1 - (height / 256)), 1)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 6, -y)
        row:Show()
        y = y + height + 2
    end
    if #zones == 0 then
        frame.Message:SetText(FiltersAreDefault() and "No reputation quests left to do." or "No quests match your filters.")
        frame.Message:Show()
        y = y + 80
    end
    frame.Content:SetHeight(y + 10)
end

function UI.RefreshList()
    if not frame or not frame:IsShown() or Data.state ~= "ready" then return end
    if frame.Strip.Sort.GenerateMenu then frame.Strip.Sort:GenerateMenu() end
    if frame.Strip.Route.GenerateMenu then frame.Strip.Route:GenerateMenu() end
    if selected == "summary" then ShowSummary()
    elseif selected == "route" then ShowRoute()
    else ShowFaction(selected) end
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    frame.Tab1:SetSelected(mode == "character")
    frame.Tab2:SetSelected(mode == "account")
    local isFaction = selected ~= "summary" and selected ~= "route"
    frame.Strip.Sort:SetShown(isFaction)
    frame.Strip.Search:SetShown(isFaction)
    frame.Strip.Route:SetShown(selected == "route")
    frame.Strip.Filter:ClearAllPoints()
    frame.Strip.Filter:SetPoint("RIGHT", selected == "route" and frame.Strip.Route or frame.Strip.Sort, "LEFT", -8, 0)
    if frame.Strip.Filter.ValidateResetState then frame.Strip.Filter:ValidateResetState() end

    if Data.state ~= "ready" then
        summaries = {}
        RefreshCategories()
        frame.Header.Points:SetText("–")
        frame.Strip.Title:SetText("")
        if Data.state == "noquestie" then
            ShowMessage("RepQuests gets its quest list from |cffffd200Questie|r.\n\nInstall or enable Questie and /reload. If Questie is installed, it may still be loading — try again in a moment.")
        else
            ShowMessage(("Loading quest data… %d%%"):format((Data.progress or 0) * 100))
            if not frame.loadingTicker then
                frame.loadingTicker = C_Timer.NewTicker(0.2, function()
                    if Data.state == "building" then
                        frame.Message:SetText(("Loading quest data… %d%%"):format((Data.progress or 0) * 100))
                    end
                end)
            end
        end
        Data.Build(function()
            if frame.loadingTicker then frame.loadingTicker:Cancel(); frame.loadingTicker = nil end
            if Data.state == "ready" then UI.Refresh() end
        end)
        return
    end

    profile = Data.Profile(mode)
    summaries = {}
    local total = 0
    for _, fid in ipairs(Data.factions) do
        local s = FilteredSummary(fid)
        if s.count > 0 then
            summaries[#summaries + 1] = s
            if s.remaining > 0 then total = total + s.remaining end
        end
    end
    frame.Header.Points:SetText(BreakUpLargeNumbers(ns.RepWhole(total)))
    RefreshCategories()
    UI.RefreshList()
end

function UI.SetMode(m)
    mode = m
    wipe(expanded)
    if m == "account" and ns.SnapshotCharacter then ns.SnapshotCharacter() end
    UI.Refresh()
end

---------------------------------------------------------------------------
-- Public
---------------------------------------------------------------------------

function ns.ToggleWindow()
    frame = frame or BuildFrame()
    frame:SetShown(not frame:IsShown())
end

function ns.OpenFaction(factionID)
    frame = frame or BuildFrame()
    selected = factionID or "summary"
    wipe(expanded)
    if frame:IsShown() then UI.Refresh() else frame:Show() end
end

function ns.OnQuestTurnedIn()
    if frame and frame:IsShown() then UI.Refresh() end
end

StaticPopupDialogs["REPQUESTS_LINK"] = {
    text = "Wowhead link — press Ctrl+C to copy:",
    button1 = CLOSE or OKAY,
    hasEditBox = true,
    editBoxWidth = 320,
    OnShow = function(self, data)
        local eb = self.EditBox or self.editBox
        if eb then eb:SetText(data or ""); eb:HighlightText(); eb:SetFocus() end
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

---------------------------------------------------------------------------
-- Button in the character window's Reputation tab
---------------------------------------------------------------------------

local function HookReputationPane()
    local detail = ReputationFrame and ReputationFrame.ReputationDetailFrame
    if not detail or detail.RepQuestsButton then return end
    local btn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
    btn:SetText("Quests")
    btn:SetSize(120, 22)
    local anchor = detail.WatchFactionCheckbox or detail.MakeInactiveCheckbox or detail.AtWarCheckbox
    if anchor then
        btn:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -8)
    else
        btn:SetPoint("BOTTOM", 0, 16)
    end
    btn:SetScript("OnClick", function()
        local idx = C_Reputation.GetSelectedFaction and C_Reputation.GetSelectedFaction()
        local data = idx and C_Reputation.GetFactionDataByIndex(idx)
        ns.OpenFaction(data and data.factionID or nil)
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("RepQuests", 1, 1, 1)
        GameTooltip:AddLine("Show the quests that give reputation with this faction.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", GameTooltip_Hide)
    detail.RepQuestsButton = btn
end

function UI.OnLogin()
    if ReputationFrame then
        pcall(HookReputationPane)
    end
end
