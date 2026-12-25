local _, ns = ...

-- The BeastScout window: one search box plus quick buttons, showing the same
-- results as /beastscout find (ns.Search), with a waypoint button per row.
-- Opened by /beastscout or the minimap button.

local ROWS = 14
local WIDTH, HEIGHT = 520, 440
local frame

-- Look ---------------------------------------------------------------------------
-- Daylight UI (an interface addon) has a public API for addons that want to
-- look like part of it. When it's loaded, BeastScout's windows use its window
-- shell, fonts, buttons and text colours; otherwise the game's own look.

local function Daylight()
    local API = DaylightUI and DaylightUI.API
    if type(API) == "table" and API.major == 1 and API.Skin then return API end
end

-- EllesmereUI and ElvUI restyle other addons' frames through their skinning
-- APIs: BeastScout builds its window from the game's own widgets and hands
-- each one over. Daylight UI wins if several are loaded. Every call is
-- guarded, so a skin that errors leaves that piece in the game's look.

-- EllesmereUI hands its skinner to the callback at login, and only while the
-- player has its third-party skins on for BeastScout.
local ellesmere
function ns.RegisterSkins()
    ellesmere = nil
    if type(EllesmereUI) == "table" and type(EllesmereUI.RegisterSkin) == "function" then
        pcall(EllesmereUI.RegisterSkin, "BeastScout", function(S) ellesmere = S end)
    end
end
ns.RegisterSkins()

local SKINNERS = {
    ellesmere = function()
        local S = ellesmere
        if type(S) ~= "table" or (S.IsEnabled and not S.IsEnabled()) then return end
        return {
            window = S.Shell and function(f) S.Shell(f) end,
            button = S.Button and function(b) S.Button(b) end,
            input = S.EditBox and function(e) S.EditBox(e) end,
            close = S.CloseButton and function(b) S.CloseButton(b) end,
            scrollbar = S.ScrollBar and function(s) S.ScrollBar(s) end,
            checkbox = S.CheckBox and function(c) S.CheckBox(c) end,
            font = S.Font and function(fs) S.Font(fs) end,
        }
    end,
    -- ElvUI's Skins module: the helpers its own skins and plugins use.
    elvui = function()
        local E = type(ElvUI) == "table" and ElvUI[1]
        if type(E) ~= "table" or type(E.GetModule) ~= "function" then return end
        local ok, S = pcall(E.GetModule, E, "Skins", true)
        if not ok or type(S) ~= "table" then return end
        local function Method(name)
            return type(S[name]) == "function" and function(obj) S[name](S, obj) end or nil
        end
        return {
            window = Method("HandleFrame"),
            button = Method("HandleButton"),
            input = Method("HandleEditBox"),
            close = Method("HandleCloseButton"),
            scrollbar = Method("HandleScrollBar"),
            checkbox = Method("HandleCheckBox"),
        }
    end,
}

local function Skinner()
    if Daylight() then return nil end
    return SKINNERS.ellesmere() or SKINNERS.elvui()
end

-- Skin one widget; true if the interface addon took it.
local function Skin(kind, obj)
    local s = obj and Skinner()
    local fn = s and s[kind]
    if not fn then return false end
    local ok, err = pcall(fn, obj)
    if not ok and ns.Debug then ns.Debug("skin", kind, "failed:", err) end
    return ok
end

-- Text colours by role, named as Daylight UI names them.
local GREY = { 0.62, 0.62, 0.62 }
local PLAIN = { TITLE = { 1, 0.82, 0 }, VALUE = { 1, 1, 1 }, TEXT = GREY, LABEL = GREY, OFF = GREY, BAD = { 1, 0.35, 0.35 } }

local function Color(fs, role)
    local API = Daylight()
    local colors = API and API.Colors and API.Colors()
    local c = (colors and colors[role]) or PLAIN[role]
    fs:SetTextColor(c[1], c[2], c[3])
end

-- size: Daylight UI's "tiny" "small" "body" "head" "title"; template: the
-- game font used without it.
local function Text(parent, size, template)
    local API = Daylight()
    if API then return API.Text(parent, size) end
    local fs = parent:CreateFontString(nil, "OVERLAY", template)
    Skin("font", fs)
    return fs
end

-- width is the least it gets: a longer label (a translation) widens it.
local function Button(parent, text, width, height)
    local API = Daylight()
    local b
    if API then
        b = API.Button(parent, text, height or 22)
    else
        b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        b:SetText(text)
        b:SetHeight(height or 22)
        Skin("button", b)
    end
    local label = b.text or (b.GetFontString and b:GetFontString())
    local wide = type(label) == "table" and label.GetStringWidth and label:GetStringWidth()
    b:SetWidth(math.max(width, (tonumber(wide) or 0) + 16))
    return b
end

-- Daylight UI's buttons keep their label in b.text.
local function SetLabel(b, text)
    if b.text then b.text:SetText(text) else b:SetText(text) end
end

-- A window's background and border.
local function Shell(f, alpha)
    local API = Daylight()
    if API then
        API.Skin(f, { window = true })
        -- Daylight UI's windows carry a thin accent line along the top edge;
        -- API.Skin leaves it out, so draw one in the player's accent.
        local line = f:CreateTexture(nil, "ARTWORK")
        line:SetTexture("Interface\\Buttons\\WHITE8X8")
        line:SetHeight(2)
        line:SetPoint("TOPLEFT", 6, -2)
        line:SetPoint("TOPRIGHT", -6, -2)
        local function Paint()
            local r, g, b = API.Accent()
            if r then line:SetVertexColor(r, g, b, 0.7) end
        end
        Paint()
        if API.On then API.On("StyleChanged", Paint, "BeastScout") end
        f.accentLine = line
    elseif Skin("window", f) then
        -- The interface addon drew the background and border.
    elseif f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.05, alpha)
    else
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.05, 0.05, alpha)
    end
end

local function Close(f)
    local API = Daylight()
    local close
    if API then
        close = API.Close(f, function() f:Hide() end)
        close:SetPoint("TOPRIGHT", -10, -10)
    else
        close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 0, 0)
        Skin("close", close)
    end
    return close
end

ns.Look = { Daylight = Daylight, Color = Color, Text = Text, Shell = Shell, Close = Close, Skin = Skin, Button = Button }

local function SavePosition(f)
    local point, _, relativePoint, x, y = f:GetPoint(1)
    BeastScoutDB.ui = { point = point, relativePoint = relativePoint, x = x, y = y }
end

-- Rows start under the title. One long enough to wrap (some translations are)
-- pushes them down; a pixel less between rows makes up for it, so a full
-- list still ends in the same place.
local function PlaceRows(f)
    local height = tonumber(f.title.GetStringHeight and f.title:GetStringHeight()) or 0
    local extra = math.max(0, height - 18)
    for i, row in ipairs(f.rows) do
        row:SetPoint("TOPLEFT", 18, -138 - extra - (i - 1) * (extra > 0 and 18 or 19))
    end
end
ns.PlaceRows = PlaceRows

local function Show(result)
    local f = frame
    for _, row in ipairs(f.rows) do row:Hide() end
    -- Hidden: only on an upgrades list whose pet has skills hidden.
    f.hidden:SetShown(result.hidden == true)
    f.note:SetWidth(WIDTH - 36 - (result.hidden and 90 or 0))
    if result.error then
        f.title:SetText(result.error)
        Color(f.title, "BAD")
        f.note:SetText("")
        return
    end
    f.title:SetText(result.title:sub(1, 1):upper() .. result.title:sub(2))
    Color(f.title, "TITLE")
    PlaceRows(f)
    for i, data in ipairs(result.rows) do
        local row = f.rows[i]
        if not row then break end
        row.full = i .. ". " .. data.text
        row.text:SetText(row.full)
        Color(row.text, data.grey and "OFF" or "VALUE")
        -- One button per row: Remove for pet stats (Show for a hidden skill), Go for a known spot.
        row.data = data
        SetLabel(row.way, data.forget and (data.forgetLabel or ns.T("Remove")) or ns.T("Go"))
        row.way:SetWidth(data.forget and 70 or 40)
        local way = data.forget ~= nil or data.spot ~= nil
        row.way:SetShown(way)
        -- Upgrade rows also get Hide, left of Go when there's one.
        row.hide:ClearAllPoints()
        if way then row.hide:SetPoint("RIGHT", row.way, "LEFT", -4, 0) else row.hide:SetPoint("RIGHT") end
        row.hide:SetShown(data.ignore ~= nil)
        row.text:SetWidth(WIDTH - 36 - 50 - (data.ignore and 54 or 0))
        row:Show()
    end
    f.note:SetText(result.note or "")
end

local function Run(query)
    frame.search:SetText(query)
    frame.search:ClearFocus()
    Show(ns.Search(query, ROWS))
end

local function UpdateFooter()
    local n = 0
    for _ in pairs(BeastScoutDB.npcs) do n = n + 1 end
    frame.footer:SetText(ns.T("%d beasts recorded by you", n))
end

local function Make()
    local f = CreateFrame("Frame", "BeastScoutFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame = f
    f:SetSize(WIDTH, HEIGHT)
    local pos = BeastScoutDB.ui
    if pos and pos.point then
        f:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
    else
        f:SetPoint("CENTER")
    end
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition(self)
    end)
    Shell(f, 0.92)
    local daylight = Daylight()
    table.insert(UISpecialFrames, "BeastScoutFrame") -- Escape closes it

    local heading = Text(f, "title", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -14)
    if daylight then
        heading:SetText("BeastScout")
        Color(heading, "TITLE")
    else
        heading:SetText("|cffabd473BeastScout|r")
    end
    Close(f)
    local settings = Button(f, ns.T("Settings"), 80)
    f.settings = settings
    settings:SetPoint("TOPRIGHT", -44, -12)
    settings:SetScript("OnClick", function() ns.ToggleSettings() end)

    -- Search box: anything /beastscout find understands.
    local search
    if daylight then
        search = daylight.Input(f, { search = true })
        search:SetSize(330, 24)
        search:SetPoint("TOPLEFT", 16, -44)
    else
        search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        search:SetSize(330, 22)
        search:SetPoint("TOPLEFT", 22, -44)
        Skin("input", search)
    end
    f.search = search
    search:SetAutoFocus(false)
    search:SetScript("OnEnterPressed", function(self) Run(self:GetText()) end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local find = Button(f, ns.T("Find"), 70)
    find:SetPoint("LEFT", search, "RIGHT", 8, 0)
    find:SetScript("OnClick", function() Run(search:GetText()) end)
    local hint = Text(f, "tiny", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", search, "BOTTOMLEFT", daylight and 2 or -4, -3)
    if daylight then Color(hint, "LABEL") end
    hint:SetText(ns.T("A skill (bite 2), family (cat), name, fast, tank, upgrades, zone, wishlist, food, pets"))

    local quick = { { "Fastest", "fast", 90 }, { "Tank", "tank", 70 }, { "Upgrades for my pet", "upgrades", 150 }, { "This zone", "zone", 90 } }
    local last
    for _, q in ipairs(quick) do
        local b = Button(f, ns.T(q[1]), q[3])
        if last then b:SetPoint("LEFT", last, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 16, -86) end
        b:SetScript("OnClick", function() Run(q[2]) end)
        last = b
    end

    local title = Text(f, "body", "GameFontNormal")
    f.title = title
    title:SetPoint("TOPLEFT", 18, -118)
    title:SetWidth(WIDTH - 36)
    title:SetJustifyH("LEFT")

    -- Result rows: text (full text in a tooltip if it's cut off) and a
    -- waypoint button.
    f.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, f)
        row:SetSize(WIDTH - 36, 18)
        row:SetPoint("TOPLEFT", 18, -138 - (i - 1) * 19)
        local text = Text(row, "small", "GameFontHighlightSmall")
        text:SetPoint("LEFT")
        text:SetWidth(WIDTH - 36 - 50)
        text:SetJustifyH("LEFT")
        text:SetWordWrap(false)
        row.text = text
        local way = Button(row, ns.T("Go"), 40, 18)
        way:SetPoint("RIGHT")
        way:SetScript("OnClick", function()
            local data = row.data
            if data and data.forget then
                data.forget()
                Run(frame.search:GetText())
            elseif data then
                ns.WaypointTo(data) -- this row's own beast, whatever was searched since
            end
        end)
        way:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(row.data and row.data.forgetTip or ns.T("Set a map waypoint"))
            GameTooltip:Show()
        end)
        way:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row.way = way
        local hide = Button(row, ns.T("Hide"), 50, 18)
        hide:SetPoint("RIGHT", way, "LEFT", -4, 0)
        hide:SetScript("OnClick", function()
            local data = row.data
            if data and data.ignore then
                ns.IgnoreCommand(data.ignore:lower())
                Run(frame.search:GetText())
            end
        end)
        hide:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(row.data and row.data.ignoreTip or ns.T("Don't suggest this skill"))
            GameTooltip:AddLine(ns.T("/beastscout ignore brings it back"), 1, 1, 1)
            GameTooltip:Show()
        end)
        hide:SetScript("OnLeave", function() GameTooltip:Hide() end)
        hide:Hide()
        row.hide = hide
        -- Full text on hover, only when the row is cut off.
        row:SetScript("OnEnter", function(self)
            if not (self.text.IsTruncated and self.text:IsTruncated()) then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetText(self.full or "", 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:Hide()
        f.rows[i] = row
    end

    local note = Text(f, "tiny", "GameFontDisableSmall")
    f.note = note
    if daylight then Color(note, "TEXT") end
    note:SetPoint("BOTTOMLEFT", 18, 40)
    note:SetWidth(WIDTH - 36)
    note:SetJustifyH("LEFT")
    local hidden = Button(f, ns.T("Hidden"), 80)
    f.hidden = hidden
    hidden:SetPoint("BOTTOMRIGHT", -14, 38)
    hidden:SetScript("OnClick", function() Run("hidden") end)
    hidden:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(ns.T("Skills you've hidden, with a button to show each again"))
        GameTooltip:Show()
    end)
    hidden:SetScript("OnLeave", function() GameTooltip:Hide() end)
    hidden:Hide()

    local footer = Text(f, "tiny", "GameFontDisableSmall")
    f.footer = footer
    if daylight then Color(footer, "LABEL") end
    footer:SetPoint("BOTTOMLEFT", 18, 18)
    local export = Button(f, ns.T("Export"), 80)
    export:SetPoint("BOTTOMRIGHT", -14, 12)
    export:SetScript("OnClick", function() ns.ShowExport() end)
    local stats = Button(f, ns.T("Pet stats"), 90)
    stats:SetPoint("RIGHT", export, "LEFT", -6, 0)
    stats:SetScript("OnClick", function() Run("stats") end)
    local pets = Button(f, ns.T("My pets"), 80)
    pets:SetPoint("RIGHT", stats, "LEFT", -6, 0)
    pets:SetScript("OnClick", function() Run("pets") end)
    -- New frames start shown; start hidden so the first toggle opens it.
    f:Hide()
end

function ns.ToggleUI(query)
    if not frame then Make() end
    if frame:IsShown() and not query then
        frame:Hide()
        return
    end
    frame:Show()
    UpdateFooter()
    if query then
        Run(query)
    elseif not frame.ran then
        -- First open: upgrades if a pet is out, otherwise the fastest beasts.
        Run(UnitExists("pet") and "upgrades" or "fast")
    end
    frame.ran = true
end

-- Drops the window so the next open builds it again (the tests try both looks).
function ns.ResetUI()
    if frame then frame:Hide() end
    frame = nil
end

-- Minimap button ---------------------------------------------------------------
-- Drag it around the minimap; /beastscout minimap hides or shows it.

local minimapButton

-- Just outside the rim, whatever size the minimap is: Forever's default UI
-- can show a bigger minimap than Classic's 140, and a fixed 80 put the button
-- inside it.
local function MinimapRadius()
    local w = Minimap.GetWidth and Minimap:GetWidth()
    return (w and w > 0) and (w / 2 + 10) or 80
end
ns.MinimapRadius = MinimapRadius

local function PlaceMinimapButton()
    local angle, r = math.rad(BeastScoutDB.minimap.angle or 200), MinimapRadius()
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

function ns.CreateMinimapButton()
    BeastScoutDB.minimap = BeastScoutDB.minimap or {}
    if minimapButton or not Minimap then return end
    local b = CreateFrame("Button", "BeastScoutMinimapButton", Minimap)
    minimapButton = b
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    local icon = b:CreateTexture(nil, "BACKGROUND")
    -- BeastScout's logo, round (Media/icon-round.tga, made by tools/make_logo.py).
    icon:SetTexture("Interface\\AddOns\\BeastScout\\Media\\icon-round")
    icon:SetSize(21, 21)
    icon:SetPoint("CENTER")
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    b:RegisterForClicks("AnyUp")
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnClick", function(_, button)
        if button == "RightButton" then ns.ToggleSettings() else ns.ToggleUI() end
    end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            local atan2 = math.atan2 or math.atan
            BeastScoutDB.minimap.angle = math.deg(atan2(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("|cffabd473BeastScout|r")
        GameTooltip:AddLine(ns.T("Click to open, right-click for settings, drag to move."), 1, 1, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    PlaceMinimapButton()
    -- Follow the minimap when another addon or a UI option resizes it.
    if Minimap.HookScript then Minimap:HookScript("OnSizeChanged", PlaceMinimapButton) end
    b:SetShown(not BeastScoutDB.minimap.hide)
end

function ns.ToggleMinimapButton()
    BeastScoutDB.minimap.hide = not BeastScoutDB.minimap.hide
    if minimapButton then minimapButton:SetShown(not BeastScoutDB.minimap.hide) end
    return not BeastScoutDB.minimap.hide
end

-- The zone window -------------------------------------------------------------------
-- Arriving in a zone with "Zone upgrades" set to Window: a small window of
-- its own lists the zone's beasts that would upgrade your pets, each with Go
-- for a waypoint. Movable (BeastScoutDB.zoneWindow keeps where), closed with
-- its button or Escape. ns.AnnounceZoneUpgrades only calls it out of combat
-- and when there's an upgrade.

local ZONE_ROWS, ZONE_WIDTH = 8, 400
local zoneFrame

local function MakeZoneWindow()
    local f = CreateFrame("Frame", "BeastScoutZoneFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    zoneFrame = f
    f:SetWidth(ZONE_WIDTH)
    local pos = BeastScoutDB.zoneWindow
    if pos and pos.point then
        f:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
    else
        f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -220)
    end
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint(1)
        BeastScoutDB.zoneWindow = { point = point, relativePoint = relativePoint, x = x, y = y }
    end)
    Shell(f, 0.88)
    table.insert(UISpecialFrames, "BeastScoutZoneFrame") -- Escape closes it
    Close(f)

    local title = Text(f, "body", "GameFontNormal")
    title:SetPoint("TOPLEFT", 14, -14)
    title:SetPoint("RIGHT", -36, 0)
    title:SetJustifyH("LEFT")
    Color(title, "TITLE")
    f.title = title

    f.rows = {}
    for i = 1, ZONE_ROWS do
        local row = CreateFrame("Button", nil, f)
        row:SetSize(ZONE_WIDTH - 28, 18)
        local text = Text(row, "small", "GameFontHighlightSmall")
        text:SetPoint("LEFT")
        text:SetJustifyH("LEFT")
        text:SetWordWrap(false)
        row.text = text
        local go = Button(row, ns.T("Go"), 40, 18)
        go:SetPoint("RIGHT")
        go:SetScript("OnClick", function() if row.data then ns.WaypointTo(row.data) end end)
        go:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(ns.T("Set a map waypoint"))
            GameTooltip:Show()
        end)
        go:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row.go = go
        -- Full text on hover, only when the row is cut off.
        row:SetScript("OnEnter", function(self)
            if not (self.text.IsTruncated and self.text:IsTruncated()) then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetText(self.full or "", 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:Hide()
        f.rows[i] = row
    end

    local note = Text(f, "tiny", "GameFontDisableSmall")
    note:SetPoint("LEFT", 14, 0)
    note:SetPoint("RIGHT", -14, 0)
    note:SetJustifyH("LEFT")
    f.note = note
    f:Hide()
end

-- Shows a zone result ({ title, rows, note }) in the zone window.
function ns.ShowZoneWindow(result, footer)
    if not zoneFrame then MakeZoneWindow() end
    local f = zoneFrame
    f.title:SetText(result.title:sub(1, 1):upper() .. result.title:sub(2))
    local titleHeight = math.max(14, f.title:GetStringHeight() or 14)
    local y, shown = -18 - titleHeight, 0
    for i, row in ipairs(f.rows) do
        local data = result.rows[i]
        if data then
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 14, y)
            row.data = data.spot and data or nil
            row.full = i .. ". " .. data.text
            row.text:SetText(row.full)
            Color(row.text, data.grey and "OFF" or "VALUE")
            row.go:SetShown(data.spot ~= nil)
            row.text:SetWidth(ZONE_WIDTH - 28 - (data.spot and ((row.go:GetWidth() or 40) + 8) or 0))
            row:Show()
            y, shown = y - 19, shown + 1
        else
            row:Hide()
        end
    end
    f.note:SetText(footer or result.note or "")
    f.note:ClearAllPoints()
    f.note:SetPoint("TOPLEFT", 14, y - 4)
    f.note:SetPoint("RIGHT", -14, 0)
    local noteHeight = (f.note:GetText() or "") ~= "" and math.max(10, f.note:GetStringHeight() or 10) or 0
    f:SetHeight(-y + noteHeight + 18)
    f:Show()
end

function ns.HideZoneWindow()
    if zoneFrame then zoneFrame:Hide() end
end
