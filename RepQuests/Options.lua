-- RepQuests: settings panel and minimap button.

local ADDON, ns = ...

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------

local button

local function PlaceButton()
    local angle = math.rad(ns.db.minimap.angle or 205)
    local radius = (Minimap:GetWidth() / 2) + 10
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function CreateMinimapButton()
    if button then return end
    button = CreateFrame("Button", "RepQuestsMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", 7, -5)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ns.ICON)
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    button:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            ns.SetMinimapShown(false)
            ns.Print("Minimap button hidden. Type /rep minimap or use the settings to bring it back.")
        else
            ns.ToggleWindow()
        end
    end)
    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            ns.db.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceButton()
        end)
    end)
    button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("RepQuests", 1, 1, 1)
        GameTooltip:AddLine("Left-click: open or close", nil, nil, nil)
        GameTooltip:AddLine("Right-click: hide this button", nil, nil, nil)
        GameTooltip:AddLine("Drag: move it", nil, nil, nil)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)
    PlaceButton()
    button:SetShown(not ns.db.minimap.hide)
end

function ns.SetMinimapShown(show)
    ns.db.minimap.hide = not show
    if show then CreateMinimapButton() end
    if button then button:SetShown(show) end
    if ns.optionsPanel and ns.optionsPanel.Refresh then ns.optionsPanel:Refresh() end
end

---------------------------------------------------------------------------
-- Settings panel (Options > AddOns > RepQuests)
---------------------------------------------------------------------------

local category

local function CreateOptions()
    local panel = CreateFrame("Frame")
    panel.name = "RepQuests"
    ns.optionsPanel = panel

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("RepQuests")
    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    sub:SetText("Every reputation quest in one place. Type /rep to open the window.")

    local checks = {}
    local y = -70
    local function check(label, tip, get, set)
        local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, y)
        local text = cb.Text or cb.text or cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        text:ClearAllPoints()
        text:SetPoint("LEFT", cb, "RIGHT", 4, 1)
        text:SetFontObject("GameFontHighlight")
        text:SetText(label)
        local note = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        note:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -2)
        note:SetText(tip)
        cb:SetScript("OnClick", function(self)
            set(self:GetChecked() and true or false)
            if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
        end)
        cb.get = get
        checks[#checks + 1] = cb
        y = y - 48
    end
    check("Show minimap button", "Right-clicking the button also hides it.",
        function() return not ns.db.minimap.hide end, function(v) ns.SetMinimapShown(v) end)
    check("Include repeatable and daily quests", "Shown with a blue ! and not counted in \"rep still to gain\".",
        function() return ns.db.showRepeatable end, function(v) ns.db.showRepeatable = v end)
    check("Show completed quests in the list", "They're listed after the ones you haven't done.",
        function() return ns.db.showCompleted end,
        function(v)
            ns.db.showCompleted = v
            if ns.db.filters then ns.db.filters.status.done = v end
        end)
    check("Show reputation in quest reward panels", "The faction tiles under \"You will receive\".",
        function() return ns.db.rewardTiles end, function(v) ns.db.rewardTiles = v end)

    function panel:Refresh()
        for _, cb in ipairs(checks) do cb:SetChecked(cb.get()) end
    end
    panel:SetScript("OnShow", panel.Refresh)

    if Settings and Settings.RegisterCanvasLayoutCategory then
        category = Settings.RegisterCanvasLayoutCategory(panel, "RepQuests")
        Settings.RegisterAddOnCategory(category)
    end
end

function ns.OpenOptions()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    end
end

function ns.OnLogin()
    CreateOptions()
    if not ns.db.minimap.hide then CreateMinimapButton() end
    if ns.UI and ns.UI.OnLogin then ns.UI.OnLogin() end
end
