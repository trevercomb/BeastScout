local _, ns = ...

-- The settings window: every on/off BeastScout has, in one place, so nobody
-- has to remember which slash command did what. The slash commands still
-- work and change the same settings. Opened by /beastscout settings, the
-- Settings button in the BeastScout window, right-clicking the minimap
-- button, or BeastScout in the game's AddOns options.

-- Tooltip lines ------------------------------------------------------------------
-- BeastScoutDB.tooltipHide[key] = true hides that line; everything shows by
-- default, so only what you turned off is saved.

function ns.TooltipShows(key)
    local hide = BeastScoutDB and BeastScoutDB.tooltipHide
    return not (hide and hide[key])
end

local function SetTooltipShows(key, on)
    BeastScoutDB.tooltipHide = BeastScoutDB.tooltipHide or {}
    BeastScoutDB.tooltipHide[key] = (not on) or nil
    if not next(BeastScoutDB.tooltipHide) then BeastScoutDB.tooltipHide = nil end
end

-- Up to 0.14.15 "pet" hid everything on your own pet's tooltip. Whoever hid
-- it keeps it hidden, parts added since included. Runs once.
function ns.SplitPetSetting()
    if BeastScoutDB.petTooltipSplit then return end
    BeastScoutDB.petTooltipSplit = true
    if ns.TooltipShows("pet") then return end
    for _, key in ipairs({ "petSpeed", "petDiet", "petTrain", "petTame" }) do SetTooltipShows(key, false) end
end

-- names: skills the tip mentions (its %s), shown under the game's own names.
local function TooltipSetting(key, label, tip, names)
    return { key = key, label = label, tip = tip, names = names,
        get = function() return ns.TooltipShows(key) end,
        set = function(on) SetTooltipShows(key, on) end }
end

-- What's in the window, in order. get() says whether it's on; set(on) turns it on or off.
-- Labels and tips are English keys, translated when the window is built (L10n.lua).
ns.SETTINGS = {
    { heading = "General" },
    { label = "Minimap button", tip = "The BeastScout button on the edge of the minimap.",
        get = function() return not (BeastScoutDB.minimap and BeastScoutDB.minimap.hide) end,
        set = function(on) if on ~= not (BeastScoutDB.minimap and BeastScoutDB.minimap.hide) then ns.ToggleMinimapButton() end end },
    { label = "Share with other BeastScout players", tip = "Swap what you tame and see with other players, in game. Your name isn't shared.",
        get = function() return ns.SharingOn() end,
        set = function(on) if on ~= ns.SharingOn() then ns.ToggleSharing() end end },
    { label = "Rare beast alert", tip = "A sound and a warning when a rare tameable beast's nameplate shows. Turn on enemy nameplates (V) for it.",
        get = function() return ns.RareAlertOn() end,
        set = function(on) if on ~= ns.RareAlertOn() then ns.ToggleRareAlert() end end },
    { label = "Zone upgrades on arrival", tip = "Beasts in the zone that would teach your pets something better, listed when you arrive: in chat, in a small window of their own, or off.",
        choices = ns.ZONE_LIST_MODES,
        get = function() return ns.ZoneListMode() end,
        set = function(mode) ns.SetZoneListMode(mode) end },
    { label = "Narrate tames in chat (debug)", tip = "Prints what BeastScout reads when you tame, for checking a tame.",
        get = function() return BeastScoutDB.debug == true end,
        set = function(on) BeastScoutDB.debug = on or nil end },

    { heading = "Beast tooltips" },
    TooltipSetting("speed", "Attack speed", "The attack speed a beast has once tamed."),
    TooltipSetting("teaches", "Skills it teaches", "The skills and ranks a beast teaches when you tame it."),
    TooltipSetting("upgrades", "Upgrades for your pets", "Which of your pets would learn something better from it."),
    TooltipSetting("family", "Family skills", "Every skill the beast's family can learn."),
    TooltipSetting("diet", "Diet", "What its family eats, with the kinds you carry food for in green."),
    TooltipSetting("food", "Food in your bags", "The food in your bags it would eat."),

    { heading = "Your own pet's tooltip" },
    TooltipSetting("petSpeed", "Your pet's attack speed", "From its %s or %s, and its speed right now when a buff or a slow changes it.",
        { "Faster Attack", "Slower Attack" }),
    TooltipSetting("petDiet", "What your pet eats", "With the kinds you carry food for in green."),
    TooltipSetting("pet", "Loyalty, happiness and training points", "And what the next loyalty step is worth."),
    TooltipSetting("petTrain", "Skills it can train now", "What %s can teach it at its level, and what it needs more training points for.",
        { "Beast Training" }),
    TooltipSetting("petTame", "Skills it could learn from a tame", "Better ranks for its level that you'd have to tame a beast for first, with the closest one's zone."),

    { heading = "Item tooltips" },
    TooltipSetting("itemFood", "Whether your pet eats an item", "On food in your bags, while your pet is out."),
}

-- Lists of things you've set, opened in the BeastScout window.
local LISTS = {
    { "Wishlist", "wishlist", "Beasts on your wishlist: their nameplate rings the rare alert." },
    { "Hidden skills", "hidden", "Skills you've told BeastScout to stop suggesting, with Show to bring each back." },
}

-- The window -----------------------------------------------------------------------

local WIDTH = 400
local ROW = 24
local frame

-- An on/off control: Daylight UI's switch when it's loaded, else the game's checkbox.
local function Toggle(parent)
    local API = ns.Look.Daylight()
    if API and API.Switch then
        local ok, sw = pcall(API.Switch, parent)
        if ok and type(sw) == "table" and type(sw.SetOn) == "function" then
            return sw, function(on) sw.SetOn(on) end
        end
    end
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    ns.Look.Skin("checkbox", cb)
    return cb, function(on) cb:SetChecked(on) end
end

local function Refresh()
    for _, row in ipairs(frame.rows) do
        if row.setting.choices then row.paint(row.setting.get()) else row.paint(row.setting.get() and true or false) end
    end
end

-- A setting with a few choices: a button showing the current one; a click
-- steps to the next.
local function ChoiceName(s, value)
    for _, c in ipairs(s.choices) do
        if c[1] == value then return ns.T(c[2]) end
    end
    return tostring(value)
end

local function NextChoice(s)
    local now = s.get()
    for i, c in ipairs(s.choices) do
        if c[1] == now then return s.choices[i % #s.choices + 1][1] end
    end
    return s.choices[1][1]
end

-- Language ---------------------------------------------------------------------------
-- A button that steps through ns.LANGUAGES. The choice is saved at once and
-- applies after a /reload, so the window offers one.

local function LanguageIndex()
    local want = BeastScoutDB.language or "auto"
    for i, lang in ipairs(ns.LANGUAGES) do
        if lang[1] == want then return i end
    end
    return 1
end

local function LanguageName(i)
    local lang = ns.LANGUAGES[i]
    return lang[1] == "auto" and ns.T(lang[2]) or lang[2]
end

local function Make()
    local Look = ns.Look
    local daylight = Look.Daylight()
    local f = CreateFrame("Frame", "BeastScoutSettingsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame = f
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    table.insert(UISpecialFrames, "BeastScoutSettingsFrame") -- Escape closes it

    local heading = Look.Text(f, "title", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -14)
    heading:SetText(daylight and ns.T("BeastScout settings") or ns.T("%s settings", "|cffabd473BeastScout|r"))
    if daylight then Look.Color(heading, "TITLE") end
    Look.Close(f)

    f.rows = {}
    local y = -46

    -- Language, first: whoever needs it may not read the rest yet.
    local langLabel = Look.Text(f, "small", "GameFontHighlight")
    langLabel:SetPoint("TOPLEFT", 20, y - 5)
    langLabel:SetText(ns.T("Language"))
    if daylight then Look.Color(langLabel, "VALUE") end
    local lang = Look.Button(f, LanguageName(LanguageIndex()), 170)
    lang:SetPoint("TOPLEFT", 120, y)
    local reload = Look.Button(f, ns.T("Reload to apply"), 120)
    reload:SetPoint("LEFT", lang, "RIGHT", 8, 0)
    reload:SetScript("OnClick", function() ReloadUI() end)
    reload:Hide()
    local function SetLangLabel(b, text)
        if b.text then b.text:SetText(text) else b:SetText(text) end
    end
    lang:SetScript("OnClick", function(self)
        local i = LanguageIndex() % #ns.LANGUAGES + 1
        BeastScoutDB.language = ns.LANGUAGES[i][1] ~= "auto" and ns.LANGUAGES[i][1] or nil
        SetLangLabel(self, LanguageName(i))
        reload:Show()
    end)
    lang:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(ns.T("Language"), 1, 1, 1)
        GameTooltip:AddLine(ns.T("Click to change BeastScout's language. Game language follows your game client; skill and family names come from the game."), nil, nil, nil, true)
        GameTooltip:Show()
    end)
    lang:SetScript("OnLeave", function() GameTooltip:Hide() end)
    y = y - 34
    for _, s in ipairs(ns.SETTINGS) do
        if s.heading then
            if #f.rows > 0 then y = y - 8 end
            local h = Look.Text(f, "head", "GameFontNormal")
            h:SetPoint("TOPLEFT", 16, y)
            h:SetText(ns.T(s.heading))
            Look.Color(h, daylight and "LABEL" or "TITLE")
            y = y - 22
        else
            -- The whole row is clickable, not just the box.
            local row = CreateFrame("Button", nil, f)
            row:SetSize(WIDTH - 40, ROW)
            row:SetPoint("TOPLEFT", 20, y)
            local toggle, paint
            if s.choices then
                -- As wide as its longest choice, so it doesn't jump as you click.
                local widest = 90
                for _, c in ipairs(s.choices) do
                    local probe = Look.Button(row, ns.T(c[2]), 90, 20)
                    widest = math.max(widest, probe:GetWidth() or 90)
                    probe:Hide()
                end
                toggle = Look.Button(row, ChoiceName(s, s.get()), widest, 20)
                toggle:SetPoint("RIGHT")
                paint = function(value)
                    local text = ChoiceName(s, value)
                    if toggle.text then toggle.text:SetText(text) else toggle:SetText(text) end
                end
            else
                toggle, paint = Toggle(row)
                toggle:SetPoint("LEFT")
            end
            local label = Look.Text(row, "small", "GameFontHighlight")
            if s.choices then
                label:SetPoint("LEFT", 4, 0)
                label:SetPoint("RIGHT", toggle, "LEFT", -8, 0)
            else
                label:SetPoint("LEFT", toggle, "RIGHT", 8, 0)
                label:SetPoint("RIGHT")
            end
            label:SetJustifyH("LEFT")
            label:SetText(ns.T(s.label))
            if daylight then Look.Color(label, "VALUE") end
            row.setting, row.toggle, row.label, row.paint = s, toggle, label, paint
            local function Flip()
                if s.choices then
                    s.set(NextChoice(s))
                    paint(s.get())
                    return
                end
                s.set(not s.get())
                paint(s.get() and true or false)
            end
            local function Tip(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(ns.T(s.label), 1, 1, 1)
                local names = {}
                for i, name in ipairs(s.names or {}) do names[i] = ns.AbilityLabel(name) end
                GameTooltip:AddLine(ns.T(s.tip, (unpack or table.unpack)(names)), nil, nil, nil, true)
                GameTooltip:Show()
            end
            row:SetScript("OnClick", Flip)
            toggle:SetScript("OnClick", Flip)
            for _, w in ipairs({ row, toggle }) do
                w:SetScript("OnEnter", Tip)
                w:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            f.rows[#f.rows + 1] = row
            y = y - ROW
        end
    end

    -- Lists you've built up, opened in the main window.
    y = y - 12
    local listHeading = Look.Text(f, "head", "GameFontNormal")
    listHeading:SetPoint("TOPLEFT", 16, y)
    listHeading:SetText(ns.T("Your lists"))
    Look.Color(listHeading, daylight and "LABEL" or "TITLE")
    y = y - 26
    local last
    f.lists = {}
    for _, l in ipairs(LISTS) do
        local b = Look.Button(f, ns.T(l[1]), 120)
        if last then b:SetPoint("LEFT", last, "RIGHT", 8, 0) else b:SetPoint("TOPLEFT", 20, y) end
        b:SetScript("OnClick", function() ns.ToggleUI(l[2]) end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(ns.T(l[3]), 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.lists[l[2]] = b
        last = b
    end
    y = y - 34

    local note = Look.Text(f, "tiny", "GameFontDisableSmall")
    note:SetPoint("TOPLEFT", 16, y)
    note:SetWidth(WIDTH - 32)
    note:SetJustifyH("LEFT")
    if daylight then Look.Color(note, "TEXT") end
    note:SetText(ns.T("The slash commands (/beastscout help) change these too."))
    y = y - 26

    f:SetSize(WIDTH, -y)
    Look.Shell(f, 0.92)
    f:SetScript("OnShow", Refresh)
    f:Hide()
end

function ns.ToggleSettings()
    if not frame then Make() end
    if frame:IsShown() then
        frame:Hide()
        return false
    end
    frame:Show()
    Refresh()
    return true
end

-- Drops the window so the next open builds it again (the tests try both looks).
function ns.ResetSettings()
    if frame then frame:Hide() end
    frame = nil
end

-- The game's AddOns options list: a short page whose button opens this window.
function ns.RegisterOptionsPage()
    local panel = CreateFrame("Frame")
    panel.name = "BeastScout"
    local text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 16, -16)
    text:SetText(ns.T("%s keeps its settings in its own window.", "|cffabd473BeastScout|r"))
    local open = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    open:SetSize(200, 24)
    open:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
    open:SetText(ns.T("Open BeastScout settings"))
    open:SetScript("OnClick", function()
        if SettingsPanel and SettingsPanel.Hide then SettingsPanel:Hide() end
        if InterfaceOptionsFrame and InterfaceOptionsFrame.Hide then InterfaceOptionsFrame:Hide() end
        if not (frame and frame:IsShown()) then ns.ToggleSettings() end
    end)
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, panel, "BeastScout")
        if ok and category then pcall(Settings.RegisterAddOnCategory, category) end
    elseif InterfaceOptions_AddCategory then
        pcall(InterfaceOptions_AddCategory, panel)
    end
    return panel
end
