local ADDON, ns = ...

local HEADER = "|cffabd473BeastScout|r"
local GREY = "|cff9d9d9d"
local FOOD_GREEN = "|cff40ff40"
local unpack = unpack or table.unpack

-- Lines we add, so Beast Lore reading can skip them.
function ns.IsOwnLine(text)
    if type(text) ~= "string" then return false end
    local speed, teaches = ns.T("Attack speed"), ns.T("Teaches")
    return text:find("^Attack speed") ~= nil or text:find("^Teaches") ~= nil
        or text:sub(1, #speed) == speed or text:sub(1, #teaches) == teaches
        or text:find("^|cffabd473BeastScout") ~= nil or text:find("^|cff9d9d9d") ~= nil
        or text:find("^" .. ns.UPGRADE_COLOR) ~= nil
end

local SOURCE_WORDS = { tame = "tamed", lore = "Beast Lore", pet = "from a pet" }
local TRUST = { lore = 2, tame = 3 }
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }

-- Where a value came from, e.g. "(you, tamed)", "(Faster Attack V, players, tamed x3)".
local function SourceLabel(layer, record, sourceField, note)
    local how = sourceField and SOURCE_WORDS[record[sourceField] or ""]
    how = how and (how == "Beast Lore" and ns.AbilityLabel(how) or ns.T(how))
    local text
    if layer == "mine" then
        text = how and ns.T("you, %s", how) or ns.T("you")
    elseif layer == "guild" and sourceField and record[sourceField:gsub("Source$", "PassedOn")] then
        text = ns.T("shared, passed on")
    elseif layer == "community" or layer == "guild" then
        local reports = record[(sourceField or ""):gsub("Source$", "Reports")]
        local who = layer == "guild" and ns.T("shared") or ns.T("players")
        text = how and ns.T("%s, %s x%d", who, how, reports or 1) or who
    else
        text = ns.T("Handbook")
    end
    return GREY .. " (" .. (note and (note .. ", ") or "") .. text .. ")|r"
end

-- Each getter returns value, trust, source field, note.
function ns.TeachesOf(r)
    -- Passed-on data (heard second-hand) ranks just below the same source seen first-hand.
    if r.teaches then
        return r.teaches, (TRUST[r.teachesSource] or 2) - (r.teachesPassedOn and 0.5 or 0), "teachesSource"
    end
end

-- A pet's swing timer comes from its Faster/Slower Attack passive, so the
-- passive (from a tame, Beast Lore or the Handbook) gives the speed. A wild
-- beast's own swing timer doesn't, which is why we never read it.
local function PassiveOf(r)
    if r.passive then return r.passive[1], r.passive[2] end
    for _, t in ipairs(r.teaches or {}) do
        if ns.PASSIVE_SPEED[t[1]] then return t[1], t[2] end
    end
end

function ns.SpeedOf(r)
    local name, rank = PassiveOf(r)
    local speed = name and ns.PASSIVE_SPEED[name][rank]
    if speed and ns.CONFIRMED_SPEED[name] and ns.CONFIRMED_SPEED[name][rank] then
        return speed, TRUST[r.teachesSource] or 2, "teachesSource", ns.AbilityLabel(name) .. " " .. (ROMAN[rank] or rank)
    end
    if r.speed and (r.speedSource == "tame" or r.speedSource == "pet") then return r.speed, r.speedPassedOn and 2.5 or 3, "speedSource" end
    if speed then
        return speed, TRUST[r.teachesSource] or 2, "teachesSource", ns.AbilityLabel(name) .. " " .. (ROMAN[rank] or rank)
    end
    if r.speed and r.speedSource ~= "seen" then return r.speed, 2, "speedSource" end
end

-- The most trusted value wins: your own notes, the bundled player data and
-- what other players shared in game. On a tie your notes win, then the
-- bundled data; in-game shares beat your notes only with two players behind
-- them. The Hunter's Handbook is the fallback.
function ns.Lookup(npcId, getter)
    if not npcId then return nil end
    local mine, community = BeastScoutDB.npcs[npcId], ns.COMMUNITY[npcId]
    local guild = BeastScoutDB.guild and BeastScoutDB.guild[npcId]
    local mv, mt, msf, mnote, cv, ct, csf, cnote, gv, gt, gsf, gnote
    if mine then mv, mt, msf, mnote = getter(mine) end
    if community then cv, ct, csf, cnote = getter(community) end
    if guild then gv, gt, gsf, gnote = getter(guild) end
    -- Shared data needs two players who saw it themselves to beat what you
    -- saw, so one forged message can't.
    local gReports = gv and gsf and guild[gsf:gsub("Source$", "Reports")] or 0
    if mv and (not cv or mt >= ct) and (not gv or mt >= gt or gReports < 2) then
        return mv, SourceLabel("mine", mine, msf, mnote)
    end
    if gv and (not cv or gt > ct) then return gv, SourceLabel("guild", guild, gsf, gnote) end
    if cv then return cv, SourceLabel("community", community, csf, cnote) end
    local handbook = ns.HANDBOOK[npcId]
    if handbook then
        local hv, _, _, hnote = getter(handbook)
        if hv then return hv, SourceLabel("handbook", handbook, nil, hnote) end
    end
end

-- A pet swings at 2.0 unless a Faster or Slower Attack passive changes it
-- (every tame without one so far was 2.0). So once a tame or Beast Lore has
-- listed a beast's skills and none of them is a speed passive, its speed is
-- 2.0. Only when nothing better is known: Beast Lore can show part of the list.
ns.BASE_SPEED = 2.0

function ns.PetSpeed(npcId)
    local speed, from = ns.Lookup(npcId, ns.SpeedOf)
    if speed or not npcId then return speed, from end
    local listed
    for _, r in ipairs({ BeastScoutDB.npcs[npcId], ns.COMMUNITY[npcId], BeastScoutDB.guild and BeastScoutDB.guild[npcId] }) do
        if r and r.teaches and #r.teaches > 0 then
            if PassiveOf(r) then return nil end
            listed = true
        end
    end
    if listed then return ns.BASE_SPEED, GREY .. " (" .. ns.T("no attack speed skill") .. ")|r" end
end

local function AddLines(tooltip, unit)
    local ok, family = ns.IsWildBeast(unit)
    if not ok then return end
    local npcId = ns.NpcIdFromGUID(UnitGUID(unit))

    tooltip:AddLine(HEADER .. " " .. ns.FamilyLabel(family)
        .. (ns.OnWishlist(npcId) and (GREY .. " (" .. ns.T("on your wishlist") .. ")|r") or ""))

    local Shows = ns.TooltipShows
    local speed, speedFrom = ns.PetSpeed(npcId)
    if not Shows("speed") then
        -- hidden in the settings
    elseif speed then
        -- Source goes on the left: long right-hand text got clipped in game.
        tooltip:AddDoubleLine(ns.T("Attack speed") .. speedFrom, string.format("%.1f", speed), 1, 1, 1, 1, 1, 1)
    else
        tooltip:AddLine(GREY .. ns.T("Attack speed: unknown until someone tames one") .. "|r")
    end

    local teaches, teachesFrom = ns.Lookup(npcId, ns.TeachesOf)
    if teaches and #teaches > 0 then
        local parts = {}
        for _, t in ipairs(teaches) do parts[#parts + 1] = ns.AbilityLabel(t[1]) .. " " .. t[2] end
        if Shows("teaches") then
            tooltip:AddDoubleLine(ns.T("Teaches") .. teachesFrom, table.concat(parts, ", "), 1, 1, 1, 0.4, 1, 0.4)
        end

        -- Your summoned pet and every pet you've had out.
        for _, line in ipairs(Shows("upgrades") and ns.UpgradeLines(teaches) or {}) do
            tooltip:AddLine(ns.UPGRADE_COLOR .. line .. "|r", nil, nil, nil, true)
        end
    end

    local info = ns.FAMILIES[family]
    if info then
        local parts = {}
        for _, a in ipairs(info.abilities) do
            local name = ns.AbilityLabel(a[1])
            parts[#parts + 1] = a[2] > 1 and (name .. " (" .. a[2] .. ")") or name
        end
        if Shows("family") then
            tooltip:AddLine(GREY .. ns.T("Family: %s", table.concat(parts, ", ")) .. "|r", nil, nil, nil, true)
        end
        -- Diet kinds you have food for in green, then that food.
        local kinds = {}
        for kind in info.diet:gmatch("[^,]+") do kinds[#kinds + 1] = kind:match("^%s*(.-)%s*$") end
        local ok, have, food = false, nil, nil
        if Shows("diet") or Shows("food") then ok, have, food = pcall(ns.DietFood, family, kinds) end
        if not ok then have, food = {}, {} end
        local shownKinds = {}
        for i, kind in ipairs(kinds) do
            shownKinds[i] = have[kind] and (FOOD_GREEN .. ns.DietLabel(kind) .. "|r" .. GREY) or ns.DietLabel(kind)
        end
        if Shows("diet") then
            tooltip:AddLine(GREY .. ns.T("Diet: %s", table.concat(shownKinds, ", ")) .. "|r", nil, nil, nil, true)
        end
        if #food > 0 and Shows("food") then
            local shown = { unpack(food, 1, math.min(#food, 3)) }
            local more = #food > 3 and ns.T(" and %d more", #food - 3) or ""
            tooltip:AddLine(GREY .. ns.T("Food in your bags:") .. " " .. FOOD_GREEN .. table.concat(shown, ", ") .. "|r"
                .. GREY .. more .. "|r", nil, nil, nil, true)
        end
    end
    tooltip:Show()
end

local function OnTooltipUnit(tooltip)
    if tooltip ~= GameTooltip then return end
    local _, unit = tooltip:GetUnit()
    if not unit or ns.IsSecret(unit) then return end
    if UnitIsUnit and UnitExists("pet") and UnitIsUnit(unit, "pet") then
        ns.AddPetLines(tooltip)
        return
    end
    ns.Observe(unit)
    ns.ReadBeastLore(tooltip, unit)
    AddLines(tooltip, unit)
end

-- Forever's client rejects OnTooltipSetUnit on GameTooltip, so without
-- TooltipDataProcessor we poll from OnUpdate and add our lines once per
-- tooltip build. A rebuild drops lines, which is how we spot a fresh one.
local added = { guid = nil, lines = 0 }

local function PollTooltip(tooltip)
    local _, unit = tooltip:GetUnit()
    if not unit or ns.IsSecret(unit) then return end
    local guid = UnitGUID(unit)
    if ns.IsSecret(guid) then return end
    if guid == added.guid and tooltip:NumLines() >= added.lines then
        -- Beast Lore can append to an open tooltip; keep reading it.
        ns.ReadBeastLore(tooltip, unit)
        return
    end
    -- Marked done even if adding fails partway, or every poll would add the
    -- same lines again on top of the half-added ones.
    local ok, err = pcall(OnTooltipUnit, tooltip)
    added.guid, added.lines = guid, tooltip:NumLines()
    if not ok then ns.Debug("tooltip error:", err) end
end

local function HookTooltip()
    ns.HookFoodTooltip()
    if TooltipDataProcessor and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnTooltipUnit)
        return
    end
    local elapsedSince = 0
    GameTooltip:HookScript("OnUpdate", function(tooltip, elapsed)
        elapsedSince = elapsedSince + (elapsed or 0)
        if elapsedSince < 0.1 then return end
        elapsedSince = 0
        pcall(PollTooltip, tooltip)
    end)
    GameTooltip:HookScript("OnHide", function() added.guid = nil end)
end

local exportFrame
local SHARE_URL = "github.com/trevercomb/BeastScout/issues/new?template=observations.yml"

function ns.ShowExport()
    local lines = ns.ExportLines()
    if #lines == 0 then
        print(HEADER .. ": " .. ns.T("nothing to export yet. Target beasts out of combat, or tame one."))
        return
    end
    if not exportFrame then
        local f = CreateFrame("Frame", "BeastScoutExportFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        f:SetSize(560, 396)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        local Look = ns.Look
        local daylight = Look.Daylight()
        Look.Shell(f, 0.85)
        local title = Look.Text(f, "body", "GameFontNormal")
        title:SetPoint("TOPLEFT", 12, daylight and -12 or -10)
        if daylight then Look.Color(title, "TITLE") end
        title:SetText(ns.T("BeastScout export: press Ctrl+C to copy, then share it at"))
        -- Edit box so the address can be selected and copied too.
        local url = CreateFrame("EditBox", nil, f)
        url:SetPoint("TOPLEFT", 12, -28)
        url:SetSize(500, 20)
        url:SetFontObject(ChatFontNormal)
        if daylight and daylight.Font then url:SetFont(daylight.Font(), 13, "") end
        url:SetAutoFocus(false)
        url:SetText(SHARE_URL)
        url:SetScript("OnTextChanged", function(self, userInput)
            if userInput then self:SetText(SHARE_URL) end
        end)
        url:SetScript("OnEscapePressed", function() f:Hide() end)
        -- Privacy, said where people decide to share.
        local privacy = Look.Text(f, "tiny", "GameFontDisableSmall")
        privacy:SetPoint("TOPLEFT", 12, -50)
        if daylight then Look.Color(privacy, "LABEL") end
        privacy:SetWidth(530)
        privacy:SetJustifyH("LEFT")
        privacy:SetText(ns.T("Private: your name isn't kept with your data, and the post is deleted once it's merged."))
        local close = Look.Close(f)
        if not daylight then close:SetPoint("TOPRIGHT", 2, 2) end
        local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -68)
        scroll:SetPoint("BOTTOMRIGHT", -32, 12)
        if not daylight then Look.Skin("scrollbar", scroll.ScrollBar) end
        local edit = CreateFrame("EditBox", nil, scroll)
        edit:SetMultiLine(true)
        edit:SetFontObject(ChatFontNormal)
        if daylight and daylight.Font then edit:SetFont(daylight.Font(), 12, "") end
        edit:SetWidth(500)
        edit:SetAutoFocus(false)
        edit:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(edit)
        f.edit = edit
        table.insert(UISpecialFrames, "BeastScoutExportFrame")
        exportFrame = f
    end
    exportFrame.edit:SetText(table.concat(lines, "\n"))
    exportFrame:Show()
    exportFrame.edit:SetFocus()
    exportFrame.edit:HighlightText()
end

-- The client interface BeastScout was built and tested for. Keep it equal to
-- "## Interface" in BeastScout.toc (a test checks). After a game patch the
-- client's number changes; say so once per new version, so players know an
-- update may be on the way rather than thinking BeastScout is broken.
local BUILT_FOR = 16001

function ns.CheckInterface()
    local client = tonumber((select(4, GetBuildInfo())))
    if not client or client == BUILT_FOR or BeastScoutDB.warnedInterface == client then return false end
    BeastScoutDB.warnedInterface = client
    print(HEADER .. ": " .. ns.T("this client is interface %d, but BeastScout was built for %d. Most things should still work; if anything looks off, check CurseForge for an update.", client, BUILT_FOR))
    return true
end
ns.BUILT_FOR = BUILT_FOR

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... ~= ADDON then return end
        BeastScoutDB = BeastScoutDB or {}
        BeastScoutDB.npcs = BeastScoutDB.npcs or {}
        ns.ApplyLanguage()
        ns.SplitPetSetting()

        -- Hunters only, unless BeastScoutDB.anyClass is set (no command or
        -- setting; /run BeastScoutDB.anyClass=true). Then other classes get
        -- everything, but share as passed on (Share.lua Pump): they send the
        -- hunter's saved data under another name, which mustn't count twice.
        if select(2, UnitClass("player")) ~= "HUNTER" then
            if BeastScoutDB.anyClass ~= true then return end
            ns.NOT_HUNTER = true
        end
        -- Not a hunter: share and gather only, no tooltip lines or alerts.
        if not ns.NOT_HUNTER then HookTooltip() end
        ns.StartCollecting(self)
        ns.StartSharing(self)
        ns.CreateMinimapButton()
        pcall(ns.RegisterOptionsPage)
        -- After the login chat spam, so it isn't lost.
        if C_Timer then C_Timer.After(8, ns.CheckInterface) end
    elseif event == "CHAT_MSG_ADDON" then
        ns.OnAddonMessage(...)
    else
        ns.OnCollectEvent(event, ...)
    end
end)

SLASH_BEASTSCOUT1 = "/beastscout"
SLASH_BEASTSCOUT2 = "/bs" -- short form; every command works with either
SlashCmdList.BEASTSCOUT = function(msg)
    msg = msg and msg:lower() or ""
    if msg == "" then
        ns.ToggleUI()
        return
    elseif msg == "export" then
        ns.ShowExport()
        return
    elseif msg == "settings" or msg == "options" or msg == "config" then
        ns.ToggleSettings()
        return
    elseif msg == "minimap" then
        print(HEADER .. ": " .. (ns.ToggleMinimapButton() and ns.T("minimap button shown.") or ns.T("minimap button hidden.")))
        return
    elseif msg:find("^probe") then
        ns.ProbeNames(msg:sub(6))
        return
    elseif msg == "sharing" then
        print(HEADER .. ": " .. (ns.ToggleSharing() and ns.T("sharing with other BeastScout players on.")
            or ns.T("sharing with other BeastScout players off.")))
        return
    elseif msg == "alert test" then
        if ns.OnNameplate("target", true) == false then
            print(HEADER .. ": " .. ns.T("target a wild beast first, then /beastscout alert test."))
        end
        return
    elseif msg == "alert" or msg == "rare alert" then
        print(HEADER .. ": " .. (ns.ToggleRareAlert() and ns.T("rare beast alert on.") or ns.T("rare beast alert off.")))
        return
    elseif msg == "channeltest" then
        ns.ProbeChannel()
        return
    elseif msg == "share" then
        local n = ns.ShareAll(true)
        print(HEADER .. ": " .. (n > 0 and ns.T("sending %d beasts, about one a second.", n)
            or ns.SharingOn() and ns.T("nothing to send yet, or nobody to send it to.")
            or ns.T("sharing is off (/beastscout sharing).")))
        return
    elseif msg == "forget shared" or msg == "forget guild" then
        ns.ForgetGuildData()
        print(HEADER .. ": " .. ns.T("forgot what other players shared."))
        return
    elseif msg == "vendors" or msg == "food vendors" then
        ns.Find("food")
        return
    elseif msg:find("^food") then
        ns.ProbeFood(msg:match("%d+"))
        return
    elseif msg == "trainer" then
        ns.ProbeTrainer()
        return
    elseif msg:find("^forget") then
        ns.ForgetRow(msg:match("%d+"))
        return
    elseif msg == "stats" then
        ns.ShowPetStats()
        return
    elseif msg == "wishlist" or msg == "wishes" then
        ns.Find("wishlist")
        return
    elseif msg == "wish" or msg:find("^wish ") then
        ns.WishCommand(msg:sub(5))
        return
    elseif msg == "ignore" or msg:find("^ignore ") then
        ns.IgnoreCommand(msg:sub(7))
        return
    elseif msg == "zone" or msg == "here" then
        ns.Find("zone")
        return
    elseif msg == "zone chat" or msg == "zone window" or msg == "zone off" then
        local mode = msg:sub(6)
        ns.SetZoneListMode(mode)
        print(HEADER .. ": " .. (mode == "chat" and ns.T("zone upgrades are listed in chat when you arrive in a zone.")
            or mode == "window" and ns.T("zone upgrades open in a small window when you arrive in a zone.")
            or ns.T("beasts that would upgrade your pets aren't listed when you arrive in a zone.")))
        return
    elseif msg == "zone auto" then
        print(HEADER .. ": " .. (ns.ToggleZoneAlert()
            and ns.T("beasts that would upgrade your pets are listed when you arrive in a zone.")
            or ns.T("beasts that would upgrade your pets aren't listed when you arrive in a zone.")))
        return
    elseif msg:find("^way") then
        ns.WayCommand(msg:sub(4))
        return
    elseif msg:find("^find") then
        ns.Find(msg:sub(5))
        return
    elseif msg == "debug" then
        BeastScoutDB.debug = not BeastScoutDB.debug
        print(HEADER .. ": " .. (BeastScoutDB.debug and ns.T("debug on.") or ns.T("debug off.")))
        return
    elseif msg == "pet" then
        -- What BeastScout can read from your current pet, for checking tames.
        if not UnitExists("pet") then
            print(HEADER .. ": " .. ns.T("no pet out."))
            return
        end
        -- Reading it also corrects a fresh tame whose rank has since changed.
        pcall(ns.RememberPet)
        local spells = ns.PetSpellbook()
        print(HEADER .. ": pet " .. tostring(UnitName("pet")) .. ", " .. tostring(UnitCreatureFamily("pet"))
            .. ", level " .. tostring(UnitLevel("pet")) .. ", swing " .. tostring(UnitAttackSpeed("pet")))
        local hStamina, hArmor = ns.HunterStats()
        print("  now: pet " .. tostring(UnitHealthMax and UnitHealthMax("pet")) .. " health, "
            .. tostring(UnitArmor and UnitArmor("pet")) .. " armor; you " .. tostring(hStamina)
            .. " stamina, " .. tostring(hArmor) .. " armor")
        print("  GUID: " .. tostring(UnitGUID("pet")))
        print("  spellbook: " .. (#spells > 0 and table.concat(spells, ", ") or "(empty)"))
        -- What BeastScout makes of it, in English (shows a passive it can't read).
        local read = {}
        for ability, rank in pairs(ns.ReadPetAbilities()) do read[#read + 1] = ability .. " " .. rank end
        table.sort(read)
        print("  read as: " .. (#read > 0 and table.concat(read, ", ") or "(nothing)"))
        return
    elseif msg == "help" then
        -- falls through to the status and command list below
    elseif msg == "reset" then
        wipe(BeastScoutDB.npcs)
        print(HEADER .. ": " .. ns.T("cleared your recorded beasts."))
        return
    end
    local function Count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
    local cov = ns.Coverage()
    print(HEADER .. ": " .. ns.T("%d beasts recorded by you, %d shared in game. Client interface: %s",
        Count(BeastScoutDB.npcs), Count(BeastScoutDB.guild or {}), tostring(select(4, GetBuildInfo()))))
    print("  " .. ns.T("%s. Every tame you share adds to it!", ns.CoverageText(cov)))
    print("  " .. ns.ShareStatus())
    -- The command words stay as typed; only the explanations are translated.
    local function Help(text) print("  " .. text) end
    Help(ns.T("/bs works as a short form of /beastscout for every command."))
    Help(ns.T("/beastscout - open the BeastScout window   /beastscout settings - every on/off in one window, tooltip lines too"))
    Help(ns.T("/beastscout minimap - hide or show its minimap button (right-click it for settings)"))
    Help(ns.T("/beastscout export - copy your observations   /beastscout reset - forget them"))
    Help(ns.T("/beastscout find bite 2 - beasts that teach a skill (or a family, or a name), closest first   /beastscout way 1 - waypoint to one"))
    Help(ns.T("/beastscout way Ashenvale 42.6 72.1 - waypoint from a guide's coordinates (way 42.6 72.1: your zone)   /beastscout way clear - remove it"))
    Help(ns.T("/beastscout find tank - best tank families   /beastscout stats - your pets' measured health and armor"))
    Help(ns.ZoneAlertOn()
        and ns.T("/beastscout zone - beasts here that would upgrade your pets   /beastscout zone auto - turn listing them on arrival off")
        or ns.T("/beastscout zone - beasts here that would upgrade your pets   /beastscout zone auto - turn listing them on arrival on"))
    Help(ns.T("/beastscout zone chat, zone window or zone off - where the zone's upgrades show when you arrive"))
    Help(ns.RareAlertOn()
        and ns.T("/beastscout find rares - rare tameable beasts seen   /beastscout alert - turn the rare beast alert (alert test: try it on your target) off")
        or ns.T("/beastscout find rares - rare tameable beasts seen   /beastscout alert - turn the rare beast alert (alert test: try it on your target) on"))
    Help(ns.T("/beastscout wish - add your target (or wish <name>) to your wishlist; its nameplate rings the rare alert   /beastscout wishlist - list them"))
    Help(ns.T("/beastscout ignore cower - stop suggesting a skill for your summoned pet (again: bring it back)   /beastscout find hidden - all pets' hidden skills"))
    Help(ns.T("/beastscout forget 2 - remove row 2 of the last stats or wishlist list (e.g. a pet you abandoned)"))
    Help(ns.SharingOn()
        and ns.T("/beastscout sharing - turn in-game sharing off   /beastscout share - send everything you've recorded now")
        or ns.T("/beastscout sharing - turn in-game sharing on   /beastscout share - send everything you've recorded now"))
    Help(ns.T("/beastscout forget shared - forget what other players shared"))
    Help(ns.T("/beastscout vendors - vendors you've visited that sell food your pet eats (find food)   /beastscout food - check pet food: hover an item first, or add an item ID"))
    Help(ns.T("/beastscout pet - what BeastScout reads from your pet   /beastscout debug - narrate tames in chat"))
end
