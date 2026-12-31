-- Offline tests for BeastScout with a fake WoW API.
-- Run from the repo root: lua tests/run.lua

local failures = 0
local realPrint = print
local function check(name, cond, detail)
    if cond then
        realPrint("ok   " .. name)
    else
        failures = failures + 1
        realPrint("FAIL " .. name .. (detail and ("  -- " .. tostring(detail)) or ""))
    end
end

-- Fake WoW API -----------------------------------------------------------------

function strsplit(sep, s)
    local out = {}
    for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
    return table.unpack(out)
end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

local units = {}
local now = 100
function GetTime() return now end
function UnitExists(u) return units[u] ~= nil end
function UnitPlayerControlled(u) return units[u] and units[u].controlled or false end
function UnitCreatureFamily(u) return units[u] and units[u].family end
function UnitGUID(u) return units[u] and units[u].guid end
function UnitName(u) return units[u] and units[u].name end
function UnitLevel(u) return units[u] and units[u].level or 0 end
function UnitAffectingCombat(u) return units[u] and units[u].combat or false end
function UnitAttackSpeed(u) return units[u] and units[u].speed end
function UnitClass() return "Hunter", "HUNTER" end
local playerFullName = { "Hunta", "Stormfang" } -- Forever: first and last name
function UnitFullName() return playerFullName[1], playerFullName[2] end
function UnitChannelInfo() return nil end
function GetBuildInfo() return "1.60.1", "0", "", 16001 end
function GetSpellInfo(id) return id == 1515 and "Tame Beast" or nil end

local timers = {}
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
local function runTimers()
    while #timers > 0 do table.remove(timers, 1)() end
end

local petSpells = {}
function HasPetSpells() return #petSpells end
function GetSpellBookItemName(i) return petSpells[i][1], petSpells[i][2] end

local function fakeFrame()
    return setmetatable({}, { __index = function() return function() end end })
end
function CreateFrame() return fakeFrame() end
SlashCmdList = {}
UISpecialFrames = {}

local printed = {}
print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end

-- Fake tooltip with real line storage.
local tooltip = { name = "GameTooltip", lines = {} }
GameTooltip = tooltip
function tooltip:GetName() return self.name end
function tooltip:NumLines() return #self.lines end
function tooltip:Show() end
function tooltip:GetUnit() return "Wolf", self.unit end
function tooltip:HookScript() end
local function setLine(i, left, right)
    tooltip.lines[i] = { left, right }
    _G["GameTooltipTextLeft" .. i] = { GetText = function() return tooltip.lines[i] and tooltip.lines[i][1] end }
    _G["GameTooltipTextRight" .. i] = { GetText = function() return tooltip.lines[i] and tooltip.lines[i][2] end }
end
function tooltip:AddLine(text) setLine(#self.lines + 1, text, nil) end
function tooltip:AddDoubleLine(l, r) setLine(#self.lines + 1, l, r) end
local function resetTooltip(unit, extra)
    for i = 1, 40 do _G["GameTooltipTextLeft" .. i], _G["GameTooltipTextRight" .. i] = nil, nil end
    tooltip.lines, tooltip.unit = {}, unit
    setLine(1, units[unit].name)
    setLine(2, "Level " .. units[unit].level .. " Beast")
    for _, l in ipairs(extra or {}) do setLine(#tooltip.lines + 1, l[1], l[2]) end
end
local function tooltipText()
    local out = {}
    for _, l in ipairs(tooltip.lines) do out[#out + 1] = (l[1] or "") .. " | " .. (l[2] or "") end
    return table.concat(out, "\n")
end

-- Load the addon in .toc order ---------------------------------------------------

local ns = {}
for _, file in ipairs({ "L10n.lua", "Locales/ptBR.lua", "Data.lua", "Training.lua", "Locale.lua", "Community.lua", "PetStats.lua", "FoodKinds.lua", "Handbook.lua", "Collect.lua", "Advice.lua", "Food.lua", "Share.lua", "UI.lua", "Settings.lua", "BeastScout.lua" }) do
    local chunk = assert(loadfile(file))
    chunk("BeastScout", ns)
end
BeastScoutDB = { npcs = {} }

-- Tests ----------------------------------------------------------------------------

check("handbook data loaded", ns.HANDBOOK[2958] and ns.HANDBOOK[2958].speed == 1.5)
check("community data loaded", type(ns.COMMUNITY) == "table")
-- Tests set their own community data; real tames would change the answers.
wipe(ns.COMMUNITY)
check("tame ability list longest first", #ns.TAME_ABILITIES[1] >= #ns.TAME_ABILITIES[#ns.TAME_ABILITIES])

check("IsOwnLine: plain text is not ours", ns.IsOwnLine("Bite (Rank 2)") == false)
check("IsOwnLine: our header", ns.IsOwnLine("|cffabd473BeastScout|r Wolf") == true)
check("IsOwnLine: our Teaches label", ns.IsOwnLine("Teaches") == true)
check("IsOwnLine: nil", ns.IsOwnLine(nil) == false)

-- Prairie Wolf, known in the bundled data.
units.mouseover = { name = "Prairie Wolf", family = "Wolf", level = 6, speed = 1.5,
    guid = "Creature-0-1-2-3-2958-0000ABCD" }
check("NpcIdFromGUID", ns.NpcIdFromGUID(units.mouseover.guid) == 2958)

resetTooltip("mouseover")
ns.Observe("mouseover")
ns.ReadBeastLore(tooltip, "mouseover")
-- Drive the real tooltip path through the TooltipDataProcessor hook.
local hooked
local hookedItem
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn)
    if kind == 0 then hookedItem = fn else hooked = fn end
end }
Enum = { TooltipDataType = { Item = 0, Unit = 1 } }
local text
do
    -- BeastScout.lua registered its handler on a fake frame; call the pieces directly.
    local chunk = assert(loadfile("BeastScout.lua"))
    local frameScript
    CreateFrame = function()
        local f = fakeFrame()
        rawset(f, "SetScript", function(_, _, fn) frameScript = fn end)
        return f
    end
    chunk("BeastScout", ns)
    frameScript(fakeFrame(), "ADDON_LOADED", "BeastScout")
end
check("tooltip hook installed", hooked ~= nil)

resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("speed from passive, labelled", text:find("|cff9d9d9d (Faster Attack III, Handbook)|r | 1.5", 1, true), text)
check("teaches on one labelled line", text:find("|cff9d9d9d (Handbook)|r | Bite 1, Faster Attack 3", 1, true), text)
check("wild swing timer not recorded", BeastScoutDB.npcs[2958].speed == nil)
check("our own lines not learned as lore", BeastScoutDB.npcs[2958].teaches == nil)

-- Unknown beast with Beast Lore lines in several formats.
units.mouseover = { name = "Test Cat", family = "Cat", level = 20, speed = 1.3,
    guid = "Creature-0-1-2-3-999001-0000ABCD" }
resetTooltip("mouseover", {
    { "Increases attack speed" },        -- must not read as a roman rank
    { "Claw (Rank 3)" },
    { "Faster Attack IV" },
    { "Abilities: Bite 2, Prowl 1" },
})
hooked(tooltip)
local r = BeastScoutDB.npcs[999001]
local taught = {}
for _, t in ipairs(r and r.teaches or {}) do taught[t[1]] = t[2] end
check("lore: Claw rank 3", taught.Claw == 3, taught.Claw)
check("lore: Faster Attack IV = 4", taught["Faster Attack"] == 4, taught["Faster Attack"])
check("lore: Bite 2 and Prowl 1 on one line", taught.Bite == 2 and taught.Prowl == 1)
check("lore: nothing else learned", (function() local n = 0 for _ in pairs(taught) do n = n + 1 end return n end)() == 4)
check("no speed from the wild swing timer", r and r.speed == nil)
text = tooltipText()
check("own Beast Lore data labelled", text:find("|cff9d9d9d (you, Beast Lore)|r | Bite 2, Claw 3, Faster Attack 4, Prowl 1", 1, true), text)
check("speed from Beast Lore passive", text:find("|cff9d9d9d (Faster Attack IV, you, Beast Lore)|r | 1.4", 1, true), text)

-- Taming: spellbook + pet swing timer override lore and seen data.
units.target = units.mouseover
ns.OnCollectEvent("UNIT_SPELLCAST_CHANNEL_START", "player", "cast-guid", 1515)
units.target = nil
units.pet = { name = "Test Cat", family = "Cat", level = 20, speed = 1.2, guid = "Pet-0-1-2-3-999001-NEW" }
petSpells = { { "Claw", "Rank 3" }, { "Faster Attack", "Rank 5" }, { "Growl", "Rank 1" } }
ns.OnCollectEvent("UNIT_PET", "player")
runTimers()
r = BeastScoutDB.npcs[999001]
taught = {}
for _, t in ipairs(r.teaches) do taught[t[1]] = t[2] end
check("tame replaces lore list", r.teachesSource == "tame" and taught.Claw == 3 and taught["Faster Attack"] == 5
    and taught.Bite == nil, r.teachesSource)
check("tame speed from Faster Attack V, not the hasted swing timer (1.2)", r.speed == 1.3 and r.speedSource == "tame")
check("tame announced", printed[#printed] and printed[#printed]:find("recorded tame of Test Cat", 1, true))

-- Lore after a tame must not downgrade it.
resetTooltip("mouseover", { { "Bite (Rank 9)" } })
ns.ReadBeastLore(tooltip, "mouseover")
check("lore can't override tame", BeastScoutDB.npcs[999001].teachesSource == "tame")

-- Export: same format the build script reads.
local lines = ns.ExportLines()
check("export skips beasts with nothing useful", #lines == 1, #lines)
check("export line format", lines[1] == '    [999001] = { name="Test Cat", family="Cat", levelMin=20, levelMax=20, '
    .. 'speed=1.3, speedSource="tame", teaches={ {"Claw", 3}, {"Faster Attack", 5} }, teachesSource="tame" },', lines[1])

ns.COMMUNITY[2958] = { name = "Prairie Wolf", family = "Wolf", speed = 1.4, speedSource = "tame", speedReports = 3 }
BeastScoutDB.npcs[2958] = nil
units.mouseover = { name = "Prairie Wolf", family = "Wolf", level = 6, speed = 9, combat = true,
    guid = "Creature-0-1-2-3-2958-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("community speed beats Handbook", text:find("|cff9d9d9d (players, tamed x3)|r | 1.4", 1, true), text)
check("teaches still fall back per field", text:find("|cff9d9d9d (Handbook)|r | Bite 1, Faster Attack 3", 1, true), text)
BeastScoutDB.npcs[2958].speed, BeastScoutDB.npcs[2958].speedSource = 1.3, "tame"
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("your notes beat community", text:find("|cff9d9d9d (you, tamed)|r | 1.3", 1, true), text)
BeastScoutDB.npcs[2958].speed, BeastScoutDB.npcs[2958].speedSource = nil, nil
BeastScoutDB.npcs[2958].teaches, BeastScoutDB.npcs[2958].teachesSource = { { "Faster Attack", 2 } }, "lore"
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("community tame beats your Beast Lore", text:find("|cff9d9d9d (players, tamed x3)|r | 1.4", 1, true), text)
ns.COMMUNITY[2958] = nil

-- Ornery Galestrider: Handbook lists its passive only under known abilities.
units.mouseover = { name = "Ornery Galestrider", family = "Tallstrider", level = 9, speed = 1.8,
    guid = "Creature-0-1-2-3-251707-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("Galestrider 1.3 from Faster Attack V", text:find("|cff9d9d9d (Faster Attack V, Handbook)|r | 1.3", 1, true), text)

-- Tame seen only at SENT, with the target already gone: use the last wild target.
units.target = { name = "Snow Leopard", family = "Cat", level = 9, guid = "Creature-0-1-2-3-1201-0000ABCD" }
ns.OnCollectEvent("PLAYER_TARGET_CHANGED")
units.target = nil
units.pet = nil
ns.OnCollectEvent("UNIT_SPELLCAST_SENT", "player", "Snow Leopard", "cast-guid-2", 1515)
-- New pet whose spellbook reads empty: still recorded on the final try.
units.pet = { name = "Cat", family = "Cat", level = 8, speed = 1.961000084877, guid = "Pet-0-6824-0-8-165189-60C1ECBE96" }
petSpells = {}
-- In game UNIT_PET fired twice for one tame; only one capture should run.
local before = #printed
BeastScoutDB.debug = true
ns.OnCollectEvent("UNIT_PET", "player")
ns.OnCollectEvent("UNIT_PET", "player")
runTimers()
BeastScoutDB.debug = false
local reads = 0
for i = before + 1, #printed do
    if printed[i]:find("pet spellbook:", 1, true) then reads = reads + 1 end
end
check("double UNIT_PET runs one capture", reads == 5, reads)
local leo = BeastScoutDB.npcs[1201]
check("tame via last wild target, empty spellbook", leo and leo.name == "Snow Leopard")
check("no readable spellbook: no speed guessed from the swing timer", leo and leo.speed == nil, leo and leo.speed)

-- Saved speeds from older versions (swing timer, buffs included) are redone.
BeastScoutDB.npcs[1216] = { name = "Shore Crawler", family = "Crab", speed = 1.7, speedSource = "tame",
    teaches = { { "Claw", 3 }, { "Pinch", 1 } }, teachesSource = "tame" }
BeastScoutDB.npcs[822] = { name = "Young Forest Bear", family = "Bear", speed = 2.13, speedSource = "tame",
    teaches = { { "Claw", 2 }, { "Slower Attack", 2 } }, teachesSource = "tame" }
BeastScoutDB.npcs[1202] = { name = "Old Cat", family = "Cat", speed = 1.96, speedSource = "tame" }
ns.FixTameSpeeds()
check("hasted crab 1.7 fixed to 2.0", BeastScoutDB.npcs[1216].speed == 2.0)
check("2.13 bear fixed to Slower Attack II's 2.5", BeastScoutDB.npcs[822].speed == 2.5)
check("tame speed without its ability list dropped", BeastScoutDB.npcs[1202].speed == nil
    and BeastScoutDB.npcs[1202].speedSource == nil)
check("unknown passive rank: no speed", ns.TameSpeed({ { "Slower Attack", 1 } }) == nil)
BeastScoutDB.npcs[1216], BeastScoutDB.npcs[822], BeastScoutDB.npcs[1202] = nil, nil, nil
check("tame announced for leopard", printed[#printed]:find("recorded tame of Snow Leopard", 1, true), printed[#printed])

-- Commands run without errors.
BeastScoutDB.debug = false
SlashCmdList.BEASTSCOUT("debug")
check("debug toggles on", BeastScoutDB.debug == true)
ns.Debug("hello")
check("debug prints", printed[#printed]:find("BeastScout debug", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("debug")
petSpells = { { "Bite", "Rank 1" }, { "Growl", "Rank 1" } }
SlashCmdList.BEASTSCOUT("pet")
check("/beastscout pet lists spellbook", printed[#printed - 1]:find("Bite Rank 1, Growl Rank 1", 1, true), printed[#printed - 1])
check("/beastscout pet says what it read", printed[#printed]:find("read as: Bite 1", 1, true), printed[#printed])
units.pet = nil
SlashCmdList.BEASTSCOUT("pet")
check("/beastscout pet with no pet", printed[#printed]:find("no pet out", 1, true), printed[#printed])

-- These check the summoned pet only, so forget pets remembered by earlier tests.
BeastScoutDB.pets = nil
-- Upgrade hints: Shal'ma (Bite 1, Claw 2, Faster Attack V) hovering a Prowler
-- (Bite 2, Faster Attack 3) should only flag Bite 2.
units.pet = { name = "Shal'ma", family = "Cat", level = 11, speed = 1.3, guid = "Pet-0-1-2-3-165189-SHAL" }
petSpells = { { "Bite", "Rank 1" }, { "Claw", "Rank 2" }, { "Faster Attack V", "" }, { "Growl", "Rank 1" } }
units.mouseover = { name = "Prowler", family = "Wolf", level = 9, guid = "Creature-0-1-2-3-118-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("upgrade line for Bite 2 only", text:find("Upgrade for Shal'ma: Bite 2 (has 1, 3 TP)|r", 1, true)
    and not text:find("Faster Attack 3 (", 1, true), text)
check("upgrade line not learned as Beast Lore", BeastScoutDB.npcs[118] == nil or BeastScoutDB.npcs[118].teaches == nil)

-- A bear hovering a Young Forest Bear: Slower Attack is never an upgrade,
-- and a cat can't take a skill outside its family.
units.mouseover = { name = "Young Forest Bear", family = "Bear", level = 8, guid = "Creature-0-1-2-3-822-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("no upgrade line when nothing is better", not text:find("Upgrade for", 1, true), text)
units.pet = nil
resetTooltip("mouseover")
hooked(tooltip)
check("no upgrade line without a pet", not tooltipText():find("Upgrade for", 1, true))

-- /beastscout find
units.player = { level = 12 }
local mark = #printed
SlashCmdList.BEASTSCOUT("find bite 2")
local found = table.concat(printed, "\n", mark + 1)
check("find lists Prowler with zone", found:find("Bite 2: Prowler (Wolf 9-10), Elwynn Forest", 1, true), found)
check("find puts tameable first", not printed[mark + 2]:find("|cff9d9d9d", 1, true), printed[mark + 2])
mark = #printed
SlashCmdList.BEASTSCOUT("find faster attack vi")
found = table.concat(printed, "\n", mark + 1)
check("find with roman rank", found:find("Faster Attack 6: The Rake", 1, true), found)
mark = #printed
SlashCmdList.BEASTSCOUT("find nonsense")
check("find explains bad query", printed[#printed]:find("find what?", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("find swipe 2")
check("an unknown rank names the ranks we know", printed[#printed]:find("no beast known yet that teaches Swipe 2. Known: Swipe 1.", 1, true), printed[#printed])

-- Zones are recorded where you see a beast.
GetRealZoneText = function() return "Dun Morogh" end
units.target = { name = "Winter Wolf", family = "Wolf", level = 7, guid = "Creature-0-1-2-3-1131-0000ABCD" }
ns.OnCollectEvent("PLAYER_TARGET_CHANGED")
check("zone recorded", BeastScoutDB.npcs[1131].zones and BeastScoutDB.npcs[1131].zones[1] == "Dun Morogh")
GetRealZoneText = nil
units.target = nil

-- Hovering your own pet shows its loyalty, happiness and training points.
units.pet = { name = "Shal'ma", family = "Cat", level = 11, guid = "Pet-0-1-2-3-165189-SHAL" }
units.mouseover = units.pet
function UnitIsUnit(a, b) return units[a] ~= nil and units[a] == units[b] end
function GetPetLoyalty() return 2, "Unruly" end
function GetPetHappiness() return 3, 125, 20 end
function GetPetTrainingPoints() return 22, 21 end
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("pet tooltip: loyalty", text:find("Loyalty | Unruly (2 of 6)", 1, true), text)
check("no next step when the numbers do not fit", not text:find(" at Submissive", 1, true), text)
check("pet tooltip: happiness and trend", text:find("Happiness | Happy (loyalty rising)", 1, true), text)
check("pet tooltip: training points", text:find("Training points | 1 free of 22", 1, true), text)
check("pet tooltip: no wild-beast lines", not text:find("Teaches", 1, true) and not text:find("Family: ", 1, true), text)

-- Newer clients may hand back tables instead.
GetPetLoyalty, GetPetHappiness, GetPetTrainingPoints = nil, nil, nil
C_PetInfo = {
    GetPetLoyalty = function() return { loyaltyLevel = 3, loyaltyName = "Submissive" } end,
    GetPetHappiness = function() return { happinessLevel = 1, loyaltyRate = -5 } end,
}
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("pet tooltip: table-shaped loyalty", text:find("Loyalty | Submissive (3 of 6)", 1, true), text)
check("pet tooltip: unhappy, loyalty dropping", text:find("Happiness | Unhappy (loyalty dropping)", 1, true), text)
check("pet tooltip: missing TP API is skipped", not text:find("Training points", 1, true), text)
-- What Forever actually returned: just the name. Level 10, 2 free of 10.
C_PetInfo = nil
units.pet.level = 10
function GetPetLoyalty() return "Unruly" end
function GetPetHappiness() return 3, 125, 20 end
function GetPetTrainingPoints() return 10, 8 end
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("name-only loyalty gets its level", text:find("Loyalty | Unruly (2 of 6)", 1, true), text)
check("next loyalty step worth", text:find("Training points | 2 free of 10 (20 at Submissive)", 1, true), text)
GetPetLoyalty, GetPetHappiness, GetPetTrainingPoints = nil, nil, nil
C_PetInfo, UnitIsUnit, units.pet, units.mouseover = nil, nil, nil, nil

-- Distance and waypoints, on a fake continent: Dun Morogh at world (0, 0) and
-- Elwynn Forest 5000 yards away, each map 1000 yards across.
local maps = {
    [1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = 2 },
    [1426] = { mapID = 1426, name = "Dun Morogh", mapType = 3, ox = 0, oy = 0 },
    [1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, ox = 0, oy = 5000 },
}
local waypoint
C_Map = {
    GetMapInfo = function(id) return maps[id] end,
    GetMapChildrenInfo = function(id) return id == 1415 and { maps[1426], maps[1429] } or {} end,
    GetWorldPosFromMapPos = function(id, v)
        local m = maps[id]
        if not m or not m.ox then return nil end
        return 0, { x = m.ox + v.x * 1000, y = m.oy + v.y * 1000 }
    end,
    GetBestMapForUnit = function() return 1426 end,
    GetPlayerMapPosition = function() return { x = 0.33, y = 0.43 } end,
    SetUserWaypoint = function(point) waypoint = point end,
    GetUserWaypoint = function() return waypoint end,
    ClearUserWaypoint = function() waypoint = nil end,
}
local mapFake = C_Map -- later tests swap C_Map out; the review tests put this back
UiMapPoint = { CreateFromCoordinates = function(id, x, y)
    return { mapID = id, x = x, y = y, uiMapID = id, position = { x = x, y = y } }
end }
local pointFake = UiMapPoint

mark = #printed
SlashCmdList.BEASTSCOUT("find bite 2")
found = table.concat(printed, "\n", mark + 1)
check("closest first: Starving Winter Wolf", printed[mark + 2]:find("1. Bite 2: Starving Winter Wolf", 1, true), found)
check("distance shown", printed[mark + 2]:find("~", 1, true) and printed[mark + 2]:find(" yd", 1, true), printed[mark + 2])
check("clickable waypoint link", printed[mark + 2]:find("|Haddon:beastscout:way:1|h[Waypoint]|h", 1, true), printed[mark + 2])
local prowler
for i = mark + 2, #printed do
    if printed[i]:find("Prowler", 1, true) then prowler = printed[i] end
end
check("Prowler further down, about 5k yards away", prowler and prowler:find("k yd", 1, true), prowler)

-- A beast known only by zone, next door, comes before a spawn point far away.
maps[1421] = { mapID = 1421, name = "Silverpine Forest", mapType = 3, ox = 0, oy = 20000 }
local saveCommunity2 = ns.COMMUNITY
ns.COMMUNITY = {
    [990001] = { name = "Far Worg", family = "Wolf", levelMin = 5, levelMax = 5, teaches = { { "Bite", 8 } },
        teachesSource = "tame", spots = { { "Silverpine Forest", 45, 78 } } },
    [990002] = { name = "Near Lurker", family = "Spider", levelMin = 5, levelMax = 5, teaches = { { "Bite", 8 } },
        teachesSource = "tame", zones = { "Elwynn Forest" } },
}
mark = #printed
SlashCmdList.BEASTSCOUT("find bite 8")
found = table.concat(printed, "\n", mark + 1)
check("zone-only beast next door sorts before a far spawn point",
    found:find("Near Lurker", 1, true) and found:find("Far Worg", 1, true)
    and found:find("Near Lurker", 1, true) < found:find("Far Worg", 1, true), found)
ns.COMMUNITY = saveCommunity2
maps[1421] = nil
mark = #printed
SlashCmdList.BEASTSCOUT("find bite 2")

SlashCmdList.BEASTSCOUT("way 1")
check("waypoint set on Dun Morogh", waypoint and waypoint.mapID == 1426 and math.abs(waypoint.x - 0.322) < 0.001,
    waypoint and (waypoint.mapID .. " " .. waypoint.x))
check("waypoint confirmed in chat", printed[#printed]:find("waypoint set for Starving Winter Wolf", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("way 99")
check("bad waypoint number explained", printed[#printed]:find("run /beastscout find first", 1, true), printed[#printed])

SlashCmdList.BEASTSCOUT("way clear")
check("way clear removes it", waypoint == nil and printed[#printed]:find("waypoint cleared", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("way Elwynn Forest 42.6 72.1")
check("way <zone> <x> <y>", waypoint and waypoint.mapID == 1429 and math.abs(waypoint.x - 0.426) < 0.0001
    and math.abs(waypoint.y - 0.721) < 0.0001, waypoint and (waypoint.mapID .. " " .. waypoint.x))
check("custom waypoint confirmed", printed[#printed]:find("waypoint set on Elwynn Forest 42.6, 72.1", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("way elwynn 10, 20")
check("way: start of a zone name, commas fine", waypoint and waypoint.mapID == 1429 and math.abs(waypoint.y - 0.2) < 0.0001)
SlashCmdList.BEASTSCOUT("way 50 60")
check("way x y: your own zone", waypoint and waypoint.mapID == 1426 and math.abs(waypoint.x - 0.5) < 0.0001)
SlashCmdList.BEASTSCOUT("way 150 20")
check("way: coordinates out of range", printed[#printed]:find("0 to 100", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("way narnia 10 20")
check("way: unknown zone named", printed[#printed]:find('no zone called "narnia"', 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("way d 10 20")
check("way: a start shared by several zones asks for more", printed[#printed]:find("more than one zone", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("way")
check("way alone explains", printed[#printed]:find("way Ashenvale 42.6 72.1", 1, true), printed[#printed])

-- You're at Dun Morogh 33, 43. A waypoint far off stays; one you reach clears.
SlashCmdList.BEASTSCOUT("way clear")
runTimers() -- the watch on the waypoints above sees them gone and stops
SlashCmdList.BEASTSCOUT("way 80 80")
table.remove(timers, 1)()
check("waypoint stays until you get there", waypoint ~= nil and #timers == 1)
SlashCmdList.BEASTSCOUT("way 33.5 43")
table.remove(timers, 1)()
check("waypoint clears when you arrive", waypoint == nil and printed[#printed]:find("you're there", 1, true), printed[#printed])
check("and stops watching", #timers == 0)
SlashCmdList.BEASTSCOUT("way 80 80")
waypoint = UiMapPoint.CreateFromCoordinates(1429, 0.1, 0.1) -- you put your own pin on the map
table.remove(timers, 1)()
check("your own map pin is left alone", waypoint and waypoint.mapID == 1429 and #timers == 0)
waypoint = nil

-- Sightings record where you stood.
units.target = { name = "Winter Wolf", family = "Wolf", level = 7, guid = "Creature-0-1-2-3-1131-0000ABCD" }
ns.OnCollectEvent("PLAYER_TARGET_CHANGED")
local spot = BeastScoutDB.npcs[1131].spots and BeastScoutDB.npcs[1131].spots[1]
check("spawn point recorded", spot and spot[1] == "Dun Morogh" and spot[2] == 33 and spot[3] == 43,
    spot and table.concat(spot, ","))
units.target, C_Map, UiMapPoint = nil, nil, nil

-- find by family, with speed in the results.
units.player = { level = 12 }
mark = #printed
SlashCmdList.BEASTSCOUT("find cat")
found = table.concat(printed, "\n", mark + 1)
check("find cat lists cats with speed", printed[mark + 1]:find(" Cats", 1, true)
    and found:find("Juvenile Snow Leopard (5-6) 1.5, Dun Morogh", 1, true), found)
check("cat results have no skill prefix", not found:find("Bite", 1, true), found)
mark = #printed
SlashCmdList.BEASTSCOUT("find wolves")
check("find wolves (plural)", printed[mark + 1]:find(" Wolves (", 1, true), printed[mark + 1])
mark = #printed
SlashCmdList.BEASTSCOUT("find birds of prey")
check("find birds of prey", printed[mark + 1]:find(" Birds of Prey (", 1, true), printed[mark + 1])
mark = #printed
SlashCmdList.BEASTSCOUT("find dragons")
check("unknown family explained", printed[#printed]:find("find what?", 1, true), printed[#printed])

-- find by beast name: part of it, any case, apostrophes ignored.
ns.COMMUNITY[990101] = { name = "Shal'ma", family = "Cat", levelMin = 10, levelMax = 10,
    spots = { { "Elwynn Forest", 50, 50 } } }
ns.COMMUNITY[990102] = { name = "Mystmane", family = "Bear", levelMin = 11, levelMax = 11 }
mark = #printed
SlashCmdList.BEASTSCOUT("find MystMane")
found = table.concat(printed, "\n", mark + 1)
check("find by name", printed[mark + 1]:find('1 beast named "mystmane"', 1, true)
    and found:find("Mystmane (Bear 11)", 1, true), found)
mark = #printed
SlashCmdList.BEASTSCOUT("find shalma")
found = table.concat(printed, "\n", mark + 1)
check("find by name ignores the apostrophe", found:find("Shal'ma (Cat 10)", 1, true), found)
mark = #printed
SlashCmdList.BEASTSCOUT("find shal")
found = table.concat(printed, "\n", mark + 1)
check("find by part of a name", found:find("Shal'ma (Cat 10)", 1, true)
    and not found:find("Mystmane", 1, true), found)
SlashCmdList.BEASTSCOUT("find zz")
check("too short a name explained", printed[#printed]:find("find what?", 1, true), printed[#printed])
ns.COMMUNITY[990101], ns.COMMUNITY[990102] = nil, nil

-- Rare alert: a rare beast's nameplate shows up.
function UnitClassification(u) return units[u] and units[u].class or "normal" end
units.nameplate3 = { name = "Ghostpaw Rare", family = "Wolf", level = 11, class = "rare",
    guid = "Creature-0-1-2-3-990201-0000ABCD" }
units.nameplate4 = { name = "Plain Wolf", family = "Wolf", level = 11,
    guid = "Creature-0-1-2-3-990202-0000ABCD" }
units.nameplate5 = { name = "Questmane", family = "Bear", level = 12, class = "rareelite",
    guid = "Creature-0-1-2-3-990203-0000ABCD" }
ns.HANDBOOK[990201] = { name = "Ghostpaw Rare", family = "Wolf", levelMin = 11, levelMax = 11 }
mark = #printed
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate4")
check("no alert for a normal beast", #printed == mark)
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate5")
check("rare not known to be tameable: quiet line saying so", printed[mark + 1]
    and printed[mark + 1]:find("may not be tameable", 1, true), printed[mark + 1])
mark = #printed
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate3")
check("rare beast alert", printed[mark + 1] and printed[mark + 1]:find("rare Wolf nearby: Ghostpaw Rare (level 11).", 1, true),
    printed[mark + 1])
check("rare beast remembered", BeastScoutDB.npcs[990201] and BeastScoutDB.npcs[990201].rare == true)
mark = #printed
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate3")
check("same rare not announced again right away", #printed == mark)
SlashCmdList.BEASTSCOUT("find rares")
found = table.concat(printed, "\n", mark + 1)
check("find rares", printed[mark + 1]:find("2 rare beasts", 1, true) and found:find("Ghostpaw Rare (Wolf 11)\n", 1, true)
    and found:find("Questmane (Bear 12), may not be tameable", 1, true) and not found:find("Plain Wolf", 1, true), found)
SlashCmdList.BEASTSCOUT("alert")
check("alert can be turned off", printed[#printed]:find("alert off", 1, true) and not ns.RareAlertOn(), printed[#printed])
now = now + 1000
mark = #printed
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate3")
check("no alert when off", #printed == mark)
SlashCmdList.BEASTSCOUT("alert")
units.target = units.nameplate4
SlashCmdList.BEASTSCOUT("alert test")
check("alert test on a normal beast", printed[#printed]:find("test: rare Wolf nearby: Plain Wolf", 1, true)
    and not BeastScoutDB.npcs[990202].rare, printed[#printed])
units.target = nil
SlashCmdList.BEASTSCOUT("alert test")
check("alert test needs a target", printed[#printed]:find("target a wild beast first", 1, true), printed[#printed])
-- Not a hunter (anyClass): the rare is still gathered, but no alarm.
units.nameplate6 = { name = "Quietpaw", family = "Wolf", level = 11, class = "rare",
    guid = "Creature-0-1-2-3-990204-0000ABCD" }
ns.HANDBOOK[990204] = { name = "Quietpaw", family = "Wolf", levelMin = 11, levelMax = 11 }
ns.NOT_HUNTER = true
mark = #printed
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate6")
check("not a hunter: rare gathered without an alert", #printed == mark
    and BeastScoutDB.npcs[990204] and BeastScoutDB.npcs[990204].rare == true, printed[#printed])
ns.NOT_HUNTER = nil
units.nameplate6, ns.HANDBOOK[990204], BeastScoutDB.npcs[990204] = nil, nil, nil

-- Wishlist: a normal beast you asked for rings the alert too.
units.target = units.nameplate4
SlashCmdList.BEASTSCOUT("wish")
check("wish: target added", ns.OnWishlist(990202) and printed[#printed]:find("added Plain Wolf to your wishlist", 1, true), printed[#printed])
units.target = nil
now = now + 1000
mark = #printed
ns.OnCollectEvent("NAME_PLATE_UNIT_ADDED", "nameplate4")
check("wishlist beast alert", printed[mark + 1] and printed[mark + 1]:find("wishlist Wolf nearby: Plain Wolf (level 11).", 1, true),
    printed[mark + 1])
mark = #printed
SlashCmdList.BEASTSCOUT("wishlist")
check("wishlist listed", printed[mark + 1] and printed[mark + 1]:find("your wishlist", 1, true)
    and table.concat(printed, "\n", mark + 1):find("Plain Wolf (Wolf 11)", 1, true), table.concat(printed, "\n", mark + 1))
SlashCmdList.BEASTSCOUT("forget 1")
check("wishlist: forget N takes one off", not ns.OnWishlist(990202), printed[#printed])
SlashCmdList.BEASTSCOUT("wish ghostpaw rare")
check("wish by name", ns.OnWishlist(990201), printed[#printed])
SlashCmdList.BEASTSCOUT("wish ghostpaw rare")
check("wish again takes it off", not ns.OnWishlist(990201) and printed[#printed]:find("took Ghostpaw Rare off", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("wish nosuchbeastzzz")
check("wish: unknown name explained", printed[#printed]:find("no beast's name has", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("wish ghostpaw")
check("wish: several matches ask for more", printed[#printed]:find("type more of the name", 1, true), printed[#printed])
check("wishlist empty explained", ns.Search("wishlist").error:find("wishlist is empty", 1, true))
BeastScoutDB.wishlist = nil
units.nameplate3, units.nameplate4, units.nameplate5 = nil, nil, nil
BeastScoutDB.npcs[990201], BeastScoutDB.npcs[990203], ns.HANDBOOK[990201] = nil, nil, nil

-- Level filter and "fast".
units.player = { level = 12 }
mark = #printed
SlashCmdList.BEASTSCOUT("find fast cat")
found = table.concat(printed, "\n", mark + 1)
check("fast cat: fastest first", printed[mark + 1]:find("fastest first", 1, true)
    and printed[mark + 2]:find(") 1.2, ", 1, true), found)
check("fast cat: hides cats above 12", printed[mark + 1]:find("above your level hidden", 1, true), printed[mark + 1])
mark = #printed
SlashCmdList.BEASTSCOUT("find fast")
found = table.concat(printed, "\n", mark + 1)
check("find fast: any family, fastest first", printed[mark + 1]:find(" beasts (", 1, true)
    and printed[mark + 1]:find("fastest first", 1, true) and printed[mark + 2]:find(") 1.2, ", 1, true), found)
check("find fast names the family", printed[mark + 2]:find("%(%a[%a ]* %d"), printed[mark + 2])
mark = #printed
SlashCmdList.BEASTSCOUT("find faster attack 3")
check("'faster attack' is still a skill", printed[mark + 1]:find("teach Faster Attack 3", 1, true), printed[mark + 1])
mark = #printed
SlashCmdList.BEASTSCOUT("find bite 3")
found = table.concat(printed, "\n", mark + 1)
check("nothing tameable: shows lowest, greyed", printed[mark + 1]:find("none you can tame yet", 1, true)
    and printed[mark + 2]:find("|cff9d9d9d", 1, true), found)
units.player = { level = 1 }
mark = #printed
SlashCmdList.BEASTSCOUT("find cat")
found = table.concat(printed, "\n", mark + 1)
check("unknown level after tameable, shown as ?", found:find("Nightsaber Guardian (level ?)", 1, true)
    and printed[mark + 2]:find("Young Nightsaber", 1, true), found)
units.player = { level = 12 }

-- find tank: families ranked by health x armor, closest beast you can tame from each.
units.player = { level = 12 }
mark = #printed
SlashCmdList.BEASTSCOUT("find tank")
found = table.concat(printed, "\n", mark + 1)
check("tank: Bear first", printed[mark + 2]:find("1. Bear (+8% health, +5% armor, Swipe)", 1, true), found)
check("tank: Boar second", printed[mark + 3]:find("2. Boar (+4% health, +9% armor, Charge)", 1, true), found)
check("tank: names a bear you can tame", printed[mark + 2]:find("): ", 1, true), printed[mark + 2])
check("tank: Cat isn't a tank", not found:find(". Cat (", 1, true), found)
check("tank: notes the unknown Forever families", found:find("Fox, Bird of Prey and Core Hound", 1, true), found)

-- Pet measurements: lowest reading per family and level.
units.pet = { name = "Shal'ma", family = "Cat", level = 10, guid = "Pet-0-1-2-3-165189-SHAL" }
local petHealth, petArmor = 500, 300
function UnitHealthMax() return petHealth end
function UnitArmor() return petArmor end
ns.MeasurePet()
petHealth, petArmor = 560, 300 -- a buff
ns.MeasurePet()
local s = BeastScoutDB.petStats.Cat[10]
check("pet stats: buffs don't raise the reading", s.health == 500 and s.armor == 300, s.health)
units.pet.combat = true
petHealth = 400
ns.MeasurePet()
check("pet stats: not measured in combat", BeastScoutDB.petStats.Cat[10].health == 500)
units.pet.combat = false
mark = #printed
SlashCmdList.BEASTSCOUT("stats")
check("/beastscout stats prints it", printed[mark + 2]:find("Cat level 10: 500 health, 300 armor (Shal'ma)", 1, true),
    printed[mark + 2])
UnitHealthMax, UnitArmor, units.pet = nil, nil, nil

-- The window. A fake that remembers text, scripts and visibility.
local function UIFake(name)
    local o = { _scripts = {}, _shown = true } -- new frames start shown, as in the game
    if name then _G[name] = o end
    return setmetatable(o, { __index = function(_, k)
        -- Like real frames: unknown fields are nil; only methods (Capitalized) exist.
        if not k:match("^%u") then return nil end
        if k == "SetText" then return function(self, v) self._text = v end end
        if k == "GetText" then return function(self) return self._text end end
        if k == "SetScript" then return function(self, n, fn) self._scripts[n] = fn end end
        if k == "Show" then return function(self) self._shown = true end end
        if k == "Hide" then return function(self) self._shown = false end end
        if k == "IsShown" then return function(self) return self._shown end end
        if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return UIFake() end end
        return function() end
    end })
end
CreateFrame = function(_, name) return UIFake(name) end
UIParent = UIFake()

units.player = { level = 12 }
units.pet = nil
SlashCmdList.BEASTSCOUT("")
local win = _G.BeastScoutFrame
check("window opens on /beastscout", win and win._shown)
check("first open without a pet shows the fastest", win and win.title._text:find("fastest first", 1, true), win and win.title._text)
check("rows filled", win.rows[1]._shown and win.rows[1].text._text:find("^1%. "), win.rows[1].text._text)
check("waypoint button shown for rows with a spot", win.rows[1].way._shown)

win.search:SetText("bite 2")
win.search._scripts.OnEnterPressed(win.search)
check("search box runs a search", win.title._text:find("teach Bite 2", 1, true), win.title._text)

ns.ToggleUI("tank")
check("quick search: tank", win.title._text:find("Tank families", 1, true), win.title._text)
local greyRow
for _, row in ipairs(win.rows) do
    if row._shown and row.text._text:find("none at your level", 1, true) then greyRow = row end
end
check("tank rows without a beast have no waypoint button", not greyRow or not greyRow.way._shown)

ns.ToggleUI("nonsense")
check("bad search shows the help in the title", win.title._text:find("find what?", 1, true), win.title._text)
check("bad search hides old rows", not win.rows[1]._shown)

ns.ToggleUI("bite 2")
mark = #printed
win.rows[1].way._scripts.OnClick(win.rows[1].way)
check("Go button sets a waypoint (or explains why not)", printed[#printed]:find("waypoint", 1, true), printed[#printed])

SlashCmdList.BEASTSCOUT("")
check("/beastscout again closes it", not win._shown)

-- Settings window: every on/off in one place, tooltip lines included.
do
    local function settingRow(label)
        for _, row in ipairs(_G.BeastScoutSettingsFrame.rows) do
            if row.label._text == label then return row end
        end
    end
    local function prairieWolf()
        units.mouseover = { name = "Prairie Wolf", family = "Wolf", level = 6, guid = "Creature-0-1-2-3-2958-0000ABCD" }
        resetTooltip("mouseover")
        hooked(tooltip)
        return tooltipText()
    end
    SlashCmdList.BEASTSCOUT("settings")
    local sf = _G.BeastScoutSettingsFrame
    check("/beastscout settings opens the settings window", sf and sf._shown)
    check("settings: every setting has a row", sf and #sf.rows == 17, sf and #sf.rows)
    local before = prairieWolf()
    check("tooltip: speed and family shown by default", before:find("Attack speed", 1, true) and before:find("Family: ", 1, true), before)
    local speedRow = settingRow("Attack speed")
    speedRow._scripts.OnClick(speedRow)
    local family = settingRow("Family skills")
    family.toggle._scripts.OnClick(family.toggle) -- the box itself works too
    text = prairieWolf()
    check("tooltip: hidden lines go", not text:find("Attack speed", 1, true) and not text:find("Family: ", 1, true)
        and text:find("Teaches", 1, true) and text:find("Diet: ", 1, true), text)
    check("tooltip: only what you hid is saved", BeastScoutDB.tooltipHide.speed and BeastScoutDB.tooltipHide.family
        and BeastScoutDB.tooltipHide.diet == nil)
    speedRow._scripts.OnClick(speedRow)
    family._scripts.OnClick(family)
    check("tooltip: shown again, nothing left saved", BeastScoutDB.tooltipHide == nil and prairieWolf() == before)
    local sharing = settingRow("Share with other BeastScout players")
    local was = ns.SharingOn()
    sharing._scripts.OnClick(sharing)
    check("settings: sharing switch", ns.SharingOn() == not was)
    sharing._scripts.OnClick(sharing)
    local mm = settingRow("Minimap button")
    mm._scripts.OnClick(mm)
    check("settings: minimap switch", BeastScoutDB.minimap.hide == true)
    mm._scripts.OnClick(mm)
    check("settings: minimap back", not BeastScoutDB.minimap.hide)
    local alert = settingRow("Rare beast alert")
    alert._scripts.OnClick(alert)
    check("settings: rare alert switch", ns.RareAlertOn() == false)
    SlashCmdList.BEASTSCOUT("alert")
    sf._scripts.OnShow(sf)
    check("settings: the slash command and the window agree", ns.RareAlertOn() == true)
    sf.lists.wishlist._scripts.OnClick(sf.lists.wishlist)
    check("settings: Wishlist opens the list", _G.BeastScoutFrame._shown and _G.BeastScoutFrame.search._text == "wishlist",
        _G.BeastScoutFrame.search._text)
    SlashCmdList.BEASTSCOUT("settings")
    check("/beastscout settings again closes it", not sf._shown)
    _G.BeastScoutFrame.settings._scripts.OnClick(_G.BeastScoutFrame.settings)
    check("the window's Settings button opens it", sf._shown)
    ns.ToggleSettings()
    SlashCmdList.BEASTSCOUT("")
end

-- With Daylight UI loaded, the window is built from its API.
local used = {}
local function dui(kind)
    return function(parent, ...)
        used[kind] = (used[kind] or 0) + 1
        local o = UIFake()
        if kind == "Button" then
            o.text = UIFake()
            o.text:SetText((...))
        end
        return o
    end
end
DaylightUI = { API = { major = 1, minor = 13,
    Skin = function() used.Skin = (used.Skin or 0) + 1 end,
    Text = dui("Text"), Button = dui("Button"), Close = dui("Close"), Input = dui("Input"),
    Colors = function() return { TITLE = { 1, 1, 0.8 }, VALUE = { 1, 1, 1 }, TEXT = { 0.9, 0.9, 0.9 },
        LABEL = { 0.8, 0.7, 0.5 }, OFF = { 0.5, 0.5, 0.5 }, BAD = { 1, 0.3, 0.3 } } end,
    Font = function() return "Fonts\\FRIZQT__.TTF" end,
    Accent = function() return 0.4, 0.9, 0.3 end,
    On = function(event) used["On:" .. event] = (used["On:" .. event] or 0) + 1 end } }
ns.ResetUI()
ns.ToggleUI("bite 2")
local dwin = _G.BeastScoutFrame
check("Daylight UI: window shell, search box and close from its API",
    used.Skin == 1 and used.Input == 1 and used.Close == 1 and used.Text and used.Button, used)
check("Daylight UI: accent line along the top, repainted on style changes",
    dwin.accentLine and used["On:StyleChanged"] == 1, used)
check("Daylight UI: rows still fill", dwin.rows[1]._shown and dwin.rows[1].text._text:find("^1%. "), dwin.rows[1].text._text)
check("Daylight UI: row buttons labelled on their own text", dwin.rows[1].way.text._text == "Go", dwin.rows[1].way.text._text)
ns.ShowExport()
check("Daylight UI: export window too", used.Skin == 2 and used.Close == 2, used)
do
    local switches = {}
    DaylightUI.API.Switch = function()
        local sw = UIFake()
        sw.SetOn = function(on) sw.on = on end
        switches[#switches + 1] = sw
        return sw
    end
    ns.ResetSettings()
    ns.ToggleSettings()
    check("Daylight UI: settings use its switches, set from the settings", #switches == 16 and switches[1].on == true
        and used.Skin == 3, #switches)
    switches[1]._scripts.OnClick(switches[1])
    check("Daylight UI: flipping a switch", switches[1].on == false and BeastScoutDB.minimap.hide == true)
    switches[1]._scripts.OnClick(switches[1])
    ns.ResetSettings()
    DaylightUI.API.Switch = nil
end
DaylightUI = { API = { major = 2, Skin = function() end } }
ns.ResetUI()
used = {}
ns.ToggleUI("bite 2")
check("Daylight UI: another major version is left alone", not used.Skin and not used.Text)
DaylightUI = nil
ns.ResetUI()
ns.ToggleUI("bite 2")
win = _G.BeastScoutFrame
SlashCmdList.BEASTSCOUT("")

-- EllesmereUI: BeastScout registers at load and skins through the S it's given.
do
    local skinned, registered = {}, nil
    local function count(kind) return function() skinned[kind] = (skinned[kind] or 0) + 1 end end
    local S = { IsEnabled = function() return true end, Shell = count("Shell"), Button = count("Button"),
        EditBox = count("EditBox"), CloseButton = count("CloseButton"), Font = count("Font") }
    EllesmereUI = { RegisterSkin = function(name, fn) registered = name; fn(S) end }
    ns.RegisterSkins()
    ns.ResetUI()
    ns.ToggleUI("bite 2")
    local ewin = _G.BeastScoutFrame
    check("EllesmereUI: registered as BeastScout", registered == "BeastScout", registered)
    check("EllesmereUI: window, search, close, buttons and text skinned",
        skinned.Shell == 1 and skinned.EditBox == 1 and skinned.CloseButton == 1
            and (skinned.Button or 0) >= 4 and (skinned.Font or 0) >= 3, skinned)
    check("EllesmereUI: rows still fill", ewin.rows[1]._shown and ewin.rows[1].text._text:find("^1%. "))
    SlashCmdList.BEASTSCOUT("")

    -- Skinning turned off for BeastScout in EllesmereUI: the game's look.
    skinned = {}
    S.IsEnabled = function() return false end
    ns.ResetUI()
    ns.ToggleUI("bite 2")
    check("EllesmereUI: skinning off leaves the window alone", next(skinned) == nil, skinned)
    SlashCmdList.BEASTSCOUT("")

    -- A skin that errors: that piece keeps the game's look, the window still works.
    S.IsEnabled = function() return true end
    S.Shell = function() error("broken skin") end
    ns.ResetUI()
    local ok = pcall(ns.ToggleUI, "bite 2")
    check("EllesmereUI: a broken skin doesn't break the window", ok and _G.BeastScoutFrame._shown
        and _G.BeastScoutFrame.rows[1]._shown)
    SlashCmdList.BEASTSCOUT("")

    -- Daylight UI wins when both are loaded.
    skinned = {}
    S.Shell = count("Shell")
    DaylightUI = { API = { major = 1, Skin = function() end, Text = dui("Text"), Button = dui("Button"),
        Close = dui("Close"), Input = dui("Input"), Accent = function() end } }
    ns.ResetUI()
    ns.ToggleUI("bite 2")
    check("Daylight UI wins over EllesmereUI", next(skinned) == nil, skinned)
    SlashCmdList.BEASTSCOUT("")
    DaylightUI, EllesmereUI = nil, nil
    ns.RegisterSkins() -- nothing to register with: no error

    -- ElvUI: its Skins module's helpers, called as methods.
    local calls = {}
    local Skins = {}
    for _, m in ipairs({ "HandleFrame", "HandleButton", "HandleEditBox", "HandleCloseButton" }) do
        Skins[m] = function(self, obj)
            calls[m] = (calls[m] or 0) + 1
            calls.self = calls.self or (self == Skins)
        end
    end
    local E = { GetModule = function(self, name) return name == "Skins" and Skins or nil end }
    ElvUI = { E }
    ns.ResetUI()
    ns.ToggleUI("bite 2")
    check("ElvUI: window, search, close and buttons skinned", calls.HandleFrame == 1 and calls.HandleEditBox == 1
        and calls.HandleCloseButton == 1 and (calls.HandleButton or 0) >= 4 and calls.self, calls)
    SlashCmdList.BEASTSCOUT("")
    -- An ElvUI without the Skins module: left alone.
    calls = {}
    E.GetModule = function() error("no module") end
    ns.ResetUI()
    ok = pcall(ns.ToggleUI, "bite 2")
    check("ElvUI: no Skins module, window still opens", ok and next(calls) == nil and _G.BeastScoutFrame._shown)
    SlashCmdList.BEASTSCOUT("")
    ElvUI = nil
    ns.ResetUI()
    ns.ToggleUI("bite 2")
    win = _G.BeastScoutFrame
    SlashCmdList.BEASTSCOUT("")
end

Minimap = UIFake()
ns.CreateMinimapButton()
check("minimap button created", _G.BeastScoutMinimapButton and _G.BeastScoutMinimapButton._shown)
SlashCmdList.BEASTSCOUT("minimap")
check("/beastscout minimap hides it", not _G.BeastScoutMinimapButton._shown and BeastScoutDB.minimap.hide == true)
SlashCmdList.BEASTSCOUT("minimap")
check("and shows it again", _G.BeastScoutMinimapButton._shown)
check("minimap radius: Classic size when unknown", ns.MinimapRadius() == 80)
Minimap.GetWidth = function() return 140 end
check("minimap radius: Classic 140 wide", ns.MinimapRadius() == 80)
Minimap.GetWidth = function() return 200 end
check("minimap radius: bigger minimap, button outside the rim", ns.MinimapRadius() == 110)
Minimap = nil

-- Rank levels: River (bear, pet level 8, knows Claw 1) and Claw 3, which needs pet level 16.
units.pet = { name = "River", family = "Bear", level = 8, guid = "Pet-0-1-2-3-165189-RIVER" }
petSpells = { { "Claw", "Rank 1" }, { "Slower Attack II", "" } }
units.mouseover = { name = "Shadowgale Ursera", family = "Bear", level = 10, guid = "Creature-0-1-2-3-250927-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("tooltip: too-young rank says the pet level", text:find("Upgrade for River: Claw 3 (at pet level 16)", 1, true), text)

units.mouseover = { name = "Windsong Crawler", family = "Crab", level = 8, guid = "Creature-0-1-2-3-254588-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("tooltip: learnable rank shows its cost", text:find("Upgrade for River: Claw 2 (has 1, 3 TP)", 1, true), text)

-- Upgrades search: best learnable rank of each skill only.
units.player = { level = 12 }
local r = ns.Search("upgrades", 50)
local all = {}
for _, row in ipairs(r.rows or {}) do all[#all + 1] = row.text end
all = table.concat(all, "\n")
check("upgrades: title names the pet level", r.title and r.title:find("(pet level 8)", 1, true), r.title or r.error)
check("upgrades: Claw 2 offered", all:find("Claw 2 (has 1, 3 TP)", 1, true), all)
local soon
for _, row in ipairs(r.rows) do
    if row.text:find("Claw 3 (at pet level 16)", 1, true) then soon = row end
end
check("upgrades: Claw 3 shown as coming soon, greyed", soon and soon.grey, all)
check("upgrades: grouped, learnable skills before coming-soon ones", r.rows[1].text:find("^Bite 2") and not r.rows[1].grey, all)
check("upgrades: at most 2 beasts per learnable rank", select(2, all:gsub("Bite 2 %(new", "")) <= 2, all)
check("upgrades: Bite 2 beats Bite 1", all:find("Bite 2 (new, 4 TP)", 1, true) and not all:find("Bite 1", 1, true), all)
check("upgrades: never Slower Attack", not all:find("Slower Attack", 1, true), all)

-- Zone list: beasts in Dun Morogh (where the fake map puts you) that would
-- teach River something, and the list on arrival.
C_Map, UiMapPoint = mapFake, pointFake
local zoneRes = ns.Search("zone", 50)
local zoneText = {}
for _, row in ipairs(zoneRes.rows or {}) do zoneText[#zoneText + 1] = row.text end
zoneText = table.concat(zoneText, "\n")
check("zone: title names the zone", zoneRes.title and zoneRes.title:find("upgrades for your pets in Dun Morogh", 1, true), zoneRes.title or zoneRes.error)
check("zone: rows name the upgrade and the pet", zoneText:find(": Claw 2 (has 1, 3 TP) for River", 1, true), zoneText)
check("zone: a weaker rank than one nearby isn't listed", zoneText:find("Bite 2", 1, true) and not zoneText:find("Bite 1", 1, true), zoneText)
local onlyHere = true
for _, row in ipairs(zoneRes.rows or {}) do
    onlyHere = onlyHere and (row.where == nil or row.where:find("Dun Morogh", 1, true) ~= nil)
end
check("zone: only beasts in Dun Morogh", onlyHere, zoneText)
check("zone: never Slower Attack", not zoneText:find("Slower Attack", 1, true), zoneText)
local seenGrey, greyLast = false, true
for _, row in ipairs(zoneRes.rows or {}) do
    if row.grey then seenGrey = true elseif seenGrey then greyLast = false end
end
check("zone: greyed rows last", greyLast, zoneText)
check("zone: limit trims and says so", #ns.Search("zone", 1).rows == 1)
local savedLevel = units.player.level
units.player.level = 1
local emptyZone = ns.Search("zone", 8)
check("zone: nothing here is a plain answer, not an error", not emptyZone.error and #emptyZone.rows == 0
    and emptyZone.title:find("nothing in Dun Morogh", 1, true), emptyZone.error or emptyZone.title)
local beforeEmpty = #printed
SlashCmdList.BEASTSCOUT("zone")
check("zone: nothing here, said in one line", #printed == beforeEmpty + 1
    and printed[#printed]:find("anything new.", 1, true), printed[#printed])
units.player.level = savedLevel
local savePets = BeastScoutDB.pets
time = function() return 1800000000 end
BeastScoutDB.pets = { ["Grizzly|Bear"] = { name = "Grizzly", family = "Bear", level = 8, known = { Claw = 1 }, seen = 1800000000 } }
local grouped = {}
for _, row in ipairs(ns.Search("zone", 50).rows or {}) do grouped[#grouped + 1] = row.text end
grouped = table.concat(grouped, " | ")
check("zone: one upgrade for two pets listed once", grouped:find("Claw 2 (has 1, 3 TP) for River, Grizzly", 1, true), grouped)
BeastScoutDB.pets, time = savePets, nil

local savedLast, savedAlert = BeastScoutDB.lastZoneAlert, BeastScoutDB.zoneAlert
BeastScoutDB.lastZoneAlert = nil
local before = #printed
ns.NOT_HUNTER = true
ns.AnnounceZoneUpgrades()
check("zone arrival: nothing for a non-hunter", #printed == before and BeastScoutDB.lastZoneAlert == nil)
ns.NOT_HUNTER = nil
ns.AnnounceZoneUpgrades()
check("zone arrival: listed", #printed > before and printed[before + 1]:find("upgrades for your pets in Dun Morogh", 1, true), printed[before + 1])
check("zone arrival: one footer line, no waypoint hint", printed[#printed]:find("zone auto turns this off", 1, true)
    and not table.concat(printed, " | ", before + 1):find("Click [Waypoint]", 1, true), printed[#printed])
check("zone arrival: remembered for a /reload", BeastScoutDB.lastZoneAlert == "Dun Morogh")
before = #printed
ns.AnnounceZoneUpgrades()
check("zone arrival: once per zone", #printed == before)
SlashCmdList.BEASTSCOUT("zone auto")
check("/beastscout zone auto turns it off", ns.ZoneListMode() == "off" and printed[#printed]:find("aren't listed", 1, true), printed[#printed])
SlashCmdList.BEASTSCOUT("zone auto")
check("and on again", ns.ZoneAlertOn() and ns.ZoneListMode() == "chat")
-- The old on/off switch carries over: off stays off.
BeastScoutDB.zoneList, BeastScoutDB.zoneAlert = nil, false
check("zone list: the old switch off means off", ns.ZoneListMode() == "off")
BeastScoutDB.zoneAlert = nil
check("zone list: chat by default", ns.ZoneListMode() == "chat")
-- Window: the zone's upgrades open in a small window of their own, not in chat.
SlashCmdList.BEASTSCOUT("zone window")
check("/beastscout zone window", ns.ZoneListMode() == "window" and printed[#printed]:find("small window", 1, true), printed[#printed])
BeastScoutDB.lastZoneAlert = nil
before = #printed
ns.AnnounceZoneUpgrades()
local zwin = _G.BeastScoutZoneFrame
check("zone window: opens on arrival, nothing in chat", #printed == before and zwin and zwin:IsShown(), #printed - before)
check("zone window: lists the zone's upgrades with Go", zwin.title:GetText():find("pets in Dun Morogh", 1, true)
    and zwin.rows[1]:IsShown() and zwin.rows[1].text:GetText():find("^1%. "), zwin.title:GetText())
local goShown = false
for _, row in ipairs(zwin.rows) do if row:IsShown() and row.go:IsShown() then goShown = true end end
check("zone window: Go on rows with a known spot", goShown)
zwin:Hide()
-- Never in combat: it waits for the fight to end, like the chat list.
units.player.combat = true
ns.SetZoneListMode("window")
BeastScoutDB.lastZoneAlert = nil
ns.AnnounceZoneUpgrades()
check("zone window: not in combat", not zwin:IsShown())
units.player.combat = nil
ns.AnnounceZoneUpgrades()
check("zone window: after the fight", zwin:IsShown())
-- Changing the setting away from Window closes it.
SlashCmdList.BEASTSCOUT("zone chat")
check("/beastscout zone chat closes the window", ns.ZoneListMode() == "chat" and not zwin:IsShown())
SlashCmdList.BEASTSCOUT("zone off")
check("/beastscout zone off", ns.ZoneListMode() == "off")
ns.SetZoneListMode("chat")
before = #printed
SlashCmdList.BEASTSCOUT("zone")
check("/beastscout zone lists it on demand", printed[before + 1] and printed[before + 1]:find("upgrades for your pets in Dun Morogh", 1, true), printed[before + 1])
BeastScoutDB.lastZoneAlert, BeastScoutDB.zoneAlert = savedLast, savedAlert
C_Map, UiMapPoint = nil, nil
units.pet, units.mouseover = nil, nil
check("upgrades: needs a pet", ns.Search("upgrades").error:find("summon your pet", 1, true))

-- No coordinates, but in your zone: sorts as close.
GetRealZoneText = function() return "Zephras Isle" end
units.player = { level = 12 }
local zr = ns.Search("bite 1", 8)
check("same-zone beast without coordinates comes first", zr.rows[1].text:find("Zephras Isle", 1, true)
    and not zr.rows[1].text:find(" yd", 1, true), zr.rows[1].text)
GetRealZoneText = nil

-- Faster Attack only comes with a tame, so it's never an upgrade.
units.pet = { name = "River", family = "Bear", level = 8, guid = "Pet-0-1-2-3-165189-RIVER" }
petSpells = { { "Claw", "Rank 1" } }
units.mouseover = { name = "Ornery Galestrider", family = "Tallstrider", level = 9, guid = "Creature-0-1-2-3-251707-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
check("Faster Attack isn't offered as an upgrade", not tooltipText():find("Upgrade for River: Faster Attack", 1, true), tooltipText())

-- /beastscout trainer runs even when none of the training APIs exist (and with fake ones).
mark = #printed
SlashCmdList.BEASTSCOUT("trainer")
check("trainer probe without APIs", printed[mark + 1]:find("Functions: none", 1, true), printed[mark + 1])
function GetNumCrafts() return 2 end
function GetCraftDisplaySkillLine() return "Beast Training" end
function GetCraftInfo(i) return ({ "Bite", "Claw" })[i], "Rank 2", "available", 0, nil, 4, 8 end
mark = #printed
SlashCmdList.BEASTSCOUT("trainer")
local probe = table.concat(printed, "\n", mark + 1)
check("trainer probe lists crafts", probe:find("Beast Training", 1, true) and probe:find("1: Bite | Rank 2 | available | 0 | nil | 4 | 8", 1, true), probe)
GetNumCrafts, GetCraftDisplaySkillLine, GetCraftInfo, units.pet, units.mouseover = nil, nil, nil, nil, nil
-- The client-wide search finds training-ish functions and namespaces.
function GetPetTrainingSkills() return {} end
C_PetTrain = { GetSkills = function() end }
mark = #printed
SlashCmdList.BEASTSCOUT("trainer")
probe = table.concat(printed, "\n", mark + 1)
check("probe finds training functions", probe:find("GetPetTrainingSkills", 1, true) and probe:find("C_PetTrain.GetSkills", 1, true), probe)
GetPetTrainingSkills, C_PetTrain = nil, nil
-- Finding the window by its "Training Points" label.
local label = { GetObjectType = function() return "FontString" end, GetText = function() return "Training Points: 0" end }
local window = { IsShown = function() return true end, GetRegions = function() return label end,
    GetDebugName = function() return "ForeverBeastTraining" end }
EnumerateFrames = function(f) if f == nil then return window end end
mark = #printed
SlashCmdList.BEASTSCOUT("trainer")
check("probe finds the window by its label", printed[#printed - 1]:find('ForeverBeastTraining ("Training Points: 0")', 1, true), printed[#printed - 1])
EnumerateFrames = nil

-- Beast Training as Forever showed it for River (2026-11-13).
local services = {
    { "Growl", "used", 132270, 1, "Rank 1" }, { "Great Stamina", "available", 136112, 1, "Rank 1" },
    { "Natural Armor", "available", 136094, 1, "Rank 1" }, { "Bite", "unavailable", 132278, 8, "Rank 2" },
    { "Claw", "unavailable", 132140, 8, "Rank 2" }, { "Growl", "unavailable", 132270, 10, "Rank 2" },
    { "Great Stamina", "unavailable", 136112, 12, "Rank 2" }, { "Natural Armor", "unavailable", 136094, 12, "Rank 2" },
}
function GetNumTrainerServices() return #services end
function GetTrainerServiceInfo(i) return table.unpack(services[i]) end
local costs = { 0, 5, 1, 4, 3, 0, 10, 5 } -- as Forever returned them
function GetTrainerServiceCost(i) return costs[i] end
local function SetTrainer(list) BeastScoutDB.trainer, BeastScoutDB.trainers = list, nil end
SetTrainer(nil)
ns.ReadBeastTraining()
local tr = ns.Trainer() and ns.Trainer().skills
check("trainer read: Bite 2 at pet level 8", tr and tr.Bite and tr.Bite[2] and tr.Bite[2].level == 8)
check("trainer read: Claw 2 at pet level 8", tr and tr.Claw and tr.Claw[2] and tr.Claw[2].level == 8)
check("trainer rank", ns.TrainerRank("Bite") == 2 and ns.TrainerRank("Cower") == 0)

-- Your own pet's tooltip: speed, diet, and what it can learn at its level.
do
    local save = { units.pet, units.mouseover, units.player, petSpells, UnitIsUnit, C_PetInfo, BeastScoutDB.tooltipHide,
        ns.Trainer(), BeastScoutDB.ignore }
    local saveTrainer
    local GREEN, DIM = "|cff40ff40", "|cff9d9d9d"
    units.player = { level = 12 }
    units.pet = { name = "River", family = "Bear", level = 10, speed = 1.6, guid = "Pet-0-1-2-3-165189-RIVER" }
    units.mouseover = units.pet
    petSpells = { { "Claw", "Rank 1" }, { "Faster Attack II", "" }, { "Growl", "Rank 1" } }
    UnitIsUnit = function(a, b) return units[a] ~= nil and units[a] == units[b] end
    C_PetInfo = { GetPetFoodTypes = function() return { "Meat", "Fish" } end }
    local points = { 10, 0 }
    GetPetTrainingPoints = function() return points[1], points[2] end
    local function hover()
        now = now + 61 -- past the kept list of tameable ranks
        resetTooltip("mouseover")
        hooked(tooltip)
        return tooltipText()
    end
    ns.ReadBeastTraining()
    local t = hover()
    check("my pet: base attack speed", t:find("Attack speed | 1.6\n", 1, true), t)
    check("my pet: what it eats", t:find("Eats | Fish, Meat", 1, true), t)
    -- Bite 2 is new (4), Claw 2 refunds Claw 1 (4 - 1), Growl 2 is free; Great Stamina 2 needs level 12.
    check("my pet: what it can train", t:find(GREEN .. "Can train: Bite 2 (4 TP), Claw 2 (3 TP), Great Stamina 1 (5 TP), "
        .. "Growl 2 (free), Natural Armor 1 (1 TP)|r", 1, true), t)
    local tames = t:match("Could learn from a tame:.*") or ""
    check("my pet: skills to tame for, not ones it can train", tames:find(GREEN .. "Cower 1 (8 TP)|r in ", 1, true)
        and not tames:find("Bite", 1, true), t)
    do -- the closest beast with the best rank, and its zone
        local saveCommunity, saveMap, savePoint, saveTrainer = ns.COMMUNITY, C_Map, UiMapPoint, ns.Trainer()
        C_Map, UiMapPoint = mapFake, pointFake -- in Dun Morogh at 33, 43
        SetTrainer(nil)
        local function beast(name, zone, x, rank, low)
            return { name = name, family = "Cat", levelMin = low or 9, levelMax = 10, teaches = { { "Cower", rank } },
                teachesSource = "tame", spots = { { zone, x, 43 } }, zones = { zone } }
        end
        ns.COMMUNITY = { [990001] = beast("Far Cat", "Elwynn Forest", 33, 1), [990002] = beast("Near Cat", "Dun Morogh", 34, 1),
            [990003] = beast("Older Cat", "Dun Morogh", 33, 1, 40) }
        check("my pet: the closest beast to tame, with its zone",
            hover():find("Cower 1 (8 TP)|r in Dun Morogh | \n      " .. DIM .. "Near Cat (9-10)|r", 1, true), tooltipText())
        -- A pet of 15 can learn Cower 2: the better rank wins, however far.
        ns.COMMUNITY[990004] = beast("Best Cat", "Elwynn Forest", 90, 2)
        units.pet.level = 15
        check("my pet: the highest rank it can learn beats a closer one",
            hover():find("Cower 2 (10 TP)|r in Elwynn Forest | \n      " .. DIM .. "Best Cat", 1, true), tooltipText())
        units.pet.level = 10
        -- With no distances, an outdoor zone still beats a dungeon.
        C_Map = nil
        ns.COMMUNITY = { [990005] = beast("A Deep Cat", "Blackfathom Deeps", 33, 1), [990006] = beast("Outdoor Cat", "Duskwood", 33, 1) }
        local saveHandbook = ns.HANDBOOK
        ns.HANDBOOK = {}
        check("my pet: an outdoor beast before a dungeon one", hover():find("in Duskwood | \n      " .. DIM .. "Outdoor Cat", 1, true), tooltipText())
        -- Also when the game names its zones in another language.
        C_Map = { GetMapInfo = function(id) return { mapID = id, name = "Zona " .. id } end }
        check("my pet: outdoor before dungeon with translated zone names",
            hover():find("in Zona " .. ns.ZONE_MAP_IDS["Duskwood"] .. " | \n      " .. DIM .. "Outdoor Cat", 1, true), tooltipText())
        ns.HANDBOOK = saveHandbook
        ns.COMMUNITY, C_Map, UiMapPoint = saveCommunity, saveMap, savePoint
        SetTrainer(saveTrainer)
    end
    points = { 10, 7 } -- 3 free
    t = hover()
    check("my pet: too few points", t:find("Can train: Claw 2 (3 TP), Growl 2 (free), Natural Armor 1", 1, true)
        and t:find(DIM .. "Not enough training points: Bite 2 (4 TP), Great Stamina 1 (5 TP)|r", 1, true), t)
    units.pet.speed = 1.39 -- a haste buff
    check("my pet: buffed speed", hover():find("Attack speed | 1.6 (1.39 now)", 1, true), tooltipText())
    units.pet.level = 7
    t = hover()
    check("my pet: nothing above its level", not t:find("Bite 2", 1, true) and not t:find("Claw 2", 1, true)
        and t:find("Great Stamina 1", 1, true), t)
    units.pet.level = 10
    BeastScoutDB.ignore = { [ns.PetKey("River", "Bear")] = { Bite = true, Cower = true } }
    t = hover()
    check("my pet: hidden skills stay hidden", not t:find("Bite", 1, true) and not t:find("Cower", 1, true), t)
    BeastScoutDB.ignore = nil
    -- Beast Training was last open with River out: what it said about Great
    -- Stamina isn't true for another bear, but Bite and Claw ranks are yours.
    units.pet.name = "Grizzly"
    t = hover()
    check("another pet: trainer-only skills left out", t:find("Claw 2 (3 TP)", 1, true)
        and not t:find("Great Stamina", 1, true) and not t:find("Growl", 1, true), t)
    units.pet.name = "River"
    petSpells = {}
    t = hover()
    check("my pet: an unread spellbook suggests nothing", not t:find("Can train", 1, true) and not t:find("from a tame", 1, true), t)
    petSpells = { { "Claw", "Rank 1" } }
    local known = ns.Trainer()
    SetTrainer(nil)
    check("my pet: asks to open Beast Training", hover():find("Open Beast Training once", 1, true), tooltipText())
    SetTrainer(known)
    -- Every part has its own switch.
    local parts = { petSpeed = "Attack speed", petDiet = "Eats", pet = "Training points", petTrain = "Can train",
        petTame = "Could learn from a tame" }
    units.pet.level = 10
    for key, label in pairs(parts) do
        local on
        for _, s in ipairs(ns.SETTINGS) do if s.key == key then on = s end end
        BeastScoutDB.tooltipHide = nil
        local shown = hover():find(label, 1, true)
        on.set(false)
        local hidden, others = hover(), true
        for other, l in pairs(parts) do if other ~= key and not hidden:find(l, 1, true) then others = false end end
        check("my pet: " .. key .. " can be turned off by itself", shown and not hidden:find(label, 1, true) and others, hidden)
    end
    BeastScoutDB.tooltipHide = { pet = true, petSpeed = true, petDiet = true, petTrain = true, petTame = true }
    check("my pet: all off leaves the tooltip alone", #tooltip.lines > 0 and not hover():find("BeastScout", 1, true), tooltipText())
    -- The old single switch carries over, once.
    BeastScoutDB.tooltipHide, BeastScoutDB.petTooltipSplit = { pet = true }, nil
    ns.SplitPetSetting()
    check("the old pet switch hides the new parts too", not ns.TooltipShows("petTrain") and not ns.TooltipShows("petSpeed"))
    BeastScoutDB.tooltipHide = { pet = true }
    ns.SplitPetSetting()
    check("the old switch carries over only once", ns.TooltipShows("petTrain"))
    GetPetTrainingPoints, BeastScoutDB.petTooltipSplit = nil, nil
    units.pet, units.mouseover, units.player, petSpells, UnitIsUnit, C_PetInfo, BeastScoutDB.tooltipHide,
        saveTrainer, BeastScoutDB.ignore = table.unpack(save, 1, 9)
    SetTrainer(saveTrainer)
end

-- Not when talking to a real class trainer.
units.npc = { name = "Regnus Thundergranite" }
SetTrainer(nil)
ns.ReadBeastTraining()
check("ignores real class trainers", ns.Trainer() == nil)
units.npc = nil
ns.ReadBeastTraining()

-- River at pet level 7 (knows Claw 1): Bite 2 and Claw 2 are "train at 8",
-- not a beast to tame; Cower still sends you to a beast.
units.player = { level = 12 }
units.pet = { name = "River", family = "Bear", level = 7, guid = "Pet-0-1-2-3-165189-RIVER" }
petSpells = { { "Claw", "Rank 1" } }
local ur = ns.Search("upgrades", 30)
local lines = {}
for _, row in ipairs(ur.rows or {}) do lines[#lines + 1] = row.text end
local ut = table.concat(lines, "\n")
check("upgrades: Bite 1 isn't trainable (only Bite 2 is listed)", not ut:find("Bite 1 (train", 1, true), ut)
check("upgrades: Bite 2 says train at pet level 8", ut:find("Bite 2 (train at pet level 8): at Beast Training", 1, true), ut)
check("upgrades: Claw 2 says train at pet level 8", ut:find("Claw 2 (train at pet level 8): at Beast Training", 1, true), ut)
check("trainer cost read", tr and tr.Claw[2].cost == 3)
check("upgrades: no beast suggested for Bite 2", not ut:find("Bite 2 (new", 1, true), ut)
check("upgrades: Cower still from a beast", ut:find("Cower 1 (new, 8 TP): ", 1, true), ut)
check("upgrades: Bite 1 still from a beast (not trainable)", ut:find("Bite 1 (new, 1 TP): ", 1, true), ut)
local bite1, bite2
for i, row in ipairs(ur.rows) do
    if row.text:find("^Bite 1 %(new") and not bite1 then bite1 = i end
    if row.text:find("^Bite 2 %(train at") then bite2 = i end
end
check("upgrades: usable Bite 1 rows before the greyed Bite 2 row", bite1 and bite2 and bite1 < bite2, ut)

-- Ignoring a skill for one pet: Cower on River the tank.
local function lastPrint() return printed[#printed] or "" end
local function rowsText(res)
    local t = {}
    for _, row in ipairs(res.rows or {}) do t[#t + 1] = row.text end
    return table.concat(t, " | ")
end
SlashCmdList.BEASTSCOUT("ignore")
check("ignore: none yet", lastPrint():find("no skills ignored for River", 1, true), lastPrint())
SlashCmdList.BEASTSCOUT("ignore cower")
check("ignore: confirms", lastPrint():find("Cower won't be suggested for River", 1, true), lastPrint())
check("ignore: stored per pet", BeastScoutDB.ignore[ns.PetKey("River", "Bear")].Cower == true)
ur = ns.Search("upgrades", 30)
check("ignore: Cower gone from upgrades", not rowsText(ur):find("Cower", 1, true), rowsText(ur))
check("ignore: other skills still listed", rowsText(ur):find("Bite 1 (new, 1 TP): ", 1, true), rowsText(ur))
check("ignore: upgrades note names it", ur.note:find("Not suggested for River: Cower", 1, true), ur.note)
check("ignore: tooltip skips it", #ns.UpgradesFor({ { "Cower", 1 } }) == 0)
local otherPet = { known = {}, name = "Shal'ma", family = "Bear", level = 7 }
check("ignore: another pet of the same family still gets it", #ns.UpgradesFor({ { "Cower", 1 } }, otherPet) == 1)
SlashCmdList.BEASTSCOUT("ignore claw")
ur = ns.Search("upgrades", 30)
check("ignore: also hides Beast Training rows", not rowsText(ur):find("Claw", 1, true), rowsText(ur))
SlashCmdList.BEASTSCOUT("ignore")
check("ignore: lists them", lastPrint():find("not suggested for River: Claw, Cower", 1, true), lastPrint())
SlashCmdList.BEASTSCOUT("ignore co")
check("ignore: a prefix works", lastPrint():find("Cower is suggested for River again", 1, true), lastPrint())
SlashCmdList.BEASTSCOUT("ignore CLAW")
check("ignore: toggling the last one clears the pet", BeastScoutDB.ignore[ns.PetKey("River", "Bear")] == nil)
SlashCmdList.BEASTSCOUT("ignore faster attack")
check("ignore: Faster Attack is never suggested anyway", lastPrint():find("never suggested", 1, true), lastPrint())
SlashCmdList.BEASTSCOUT("ignore nonsense")
check("ignore: unknown skill", lastPrint():find("no pet skill called \"nonsense\"", 1, true), lastPrint())
ur = ns.Search("upgrades", 30)
check("ignore: Cower back after un-ignoring", rowsText(ur):find("Cower 1 (new, 8 TP): ", 1, true), rowsText(ur))
check("ignore: no note when nothing's ignored", not ur.note:find("Not suggested", 1, true), ur.note)
local savedPet = units.pet
units.pet = nil
SlashCmdList.BEASTSCOUT("ignore cower")
check("ignore: needs a pet", lastPrint():find("summon the pet first", 1, true), lastPrint())
units.pet = savedPet

-- The window's Hide button on upgrade rows.
ns.ToggleUI("upgrades")
local uwin = _G.BeastScoutFrame
local cowerRow
for _, row in ipairs(uwin.rows) do
    if row._shown and row.data.text:find("^Cower 1") then cowerRow = row break end
end
check("hide button: on upgrade rows", cowerRow and cowerRow.hide._shown, cowerRow and cowerRow.data.text)
check("hide button: tooltip names skill and pet", cowerRow and cowerRow.data.ignoreTip == "Don't suggest Cower for River")
local trainRow
for _, row in ipairs(uwin.rows) do
    if row._shown and row.data.text:find("at Beast Training", 1, true) then trainRow = row break end
end
check("hide button: Beast Training rows too (no Go button)", trainRow and trainRow.hide._shown and not trainRow.way._shown)
cowerRow.hide._scripts.OnClick(cowerRow.hide)
check("hide button: ignores the skill", ns.Ignored({ name = "River", family = "Bear" }, "Cower"))
local stillCower = false
for _, row in ipairs(uwin.rows) do
    if row._shown and row.data.text:find("Cower", 1, true) then stillCower = true end
end
check("hide button: list refreshes without it", not stillCower and uwin.title._text:find("Best upgrades for River", 1, true), uwin.title._text)
ns.ToggleUI("bite 2")
local anyHide = false
for _, row in ipairs(uwin.rows) do if row._shown and row.hide._shown then anyHide = true end end
check("hide button: not on other lists", not anyHide)
check("hidden button: not on other lists", not uwin.hidden._shown)

-- Hidden skills: a list with a Show button, reached from the Upgrades screen.
ns.ToggleUI("upgrades")
check("hidden button: on Upgrades when the pet has hidden skills", uwin.hidden._shown)
uwin.hidden._scripts.OnClick(uwin.hidden)
check("hidden list: titled", uwin.title._text:find("Skills hidden from your pets' upgrades", 1, true), uwin.title._text)
check("hidden list: names skill, pet and family", uwin.rows[1]._shown and uwin.rows[1].data.text == "Cower: hidden for River (Bear)", uwin.rows[1].data and uwin.rows[1].data.text)
check("hidden list: button says Show", uwin.rows[1].way._shown and uwin.rows[1].way._text == "Show", uwin.rows[1].way._text)
check("hidden list: Show tooltip", uwin.rows[1].data.forgetTip == "Suggest Cower for River again")
check("hidden list: no Hidden button on itself", not uwin.hidden._shown)
-- Another pet's hidden skill is listed too, without summoning it.
BeastScoutDB.ignore[ns.PetKey("Shal'ma", "Cat")] = { Bite = true }
local hres = ns.Search("hidden")
check("hidden list: every pet, sorted by pet", #hres.rows == 2 and hres.rows[1].pet == "River" and hres.rows[2].text == "Bite: hidden for Shal'ma (Cat)",
    hres.rows[2] and hres.rows[2].text)
hres.rows[2].forget()
check("hidden list: Show on another pet works without it out", BeastScoutDB.ignore[ns.PetKey("Shal'ma", "Cat")] == nil)
ns.ToggleUI("hidden")
uwin.rows[1].way._scripts.OnClick(uwin.rows[1].way)
check("hidden list: Show brings the skill back", not ns.Ignored({ name = "River", family = "Bear" }, "Cower"))
check("hidden list: refreshes to a plain empty answer", uwin.title._text:find("No skills are hidden", 1, true) and not uwin.rows[1]._shown, uwin.title._text)
ns.ToggleUI("upgrades")
check("hidden button: gone once nothing is hidden", not uwin.hidden._shown)
check("hidden: 'ignored' works as a search too", ns.Search("ignored").none == true)
uwin:Hide()

-- At pet level 8 Bite 2 becomes "train it" and comes first.
units.pet.level = 8
ur = ns.Search("upgrades", 30)
check("upgrades: train-now row first", ur.rows[1].text:find("(train it, ", 1, true), ur.rows[1].text)
local trainNow = {}
for _, row in ipairs(ur.rows) do trainNow[#trainNow + 1] = row.text end
trainNow = table.concat(trainNow, "\n")
check("Claw 2 costs 3 TP, from Beast Training (Handbook says 4)", trainNow:find("Claw 2 (train it, 3 TP)", 1, true), trainNow)
-- Beast tooltips skip ranks you can already train: the beast adds nothing.
units.mouseover = { name = "Coyote", family = "Wolf", level = 10, guid = "Creature-0-1-2-3-1201-0000ABCD" }
ns.COMMUNITY[1201] = { name = "Coyote", family = "Wolf", teaches = { { "Bite", 2 } }, teachesSource = "tame" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("no tooltip upgrade for a rank you can already train", not text:find("Upgrade for River: Bite 2", 1, true), text)
ns.COMMUNITY[1201], units.mouseover = nil, nil

-- With Shalma out (knows Bite 2), Beast Training says Bite 2 costs 0: keep the real 4.
services[4][2] = "used"
costs[4] = 0
ns.ReadBeastTraining()
check("a known rank keeps the cost seen before", ns.Trainer().skills.Bite[2].cost == 4,
    tostring(ns.Trainer().skills.Bite[2].cost))
-- Data saved before this fix: Bite 2 "used" at 0. Reading it again mustn't keep the 0.
ns.Trainer().skills.Bite[2] = { state = "used", level = 8, cost = 0 }
ns.ReadBeastTraining()
check("an old 0 from a known rank isn't carried over", ns.Trainer().skills.Bite[2].cost == nil)
SetTrainer(nil)
ns.ReadBeastTraining()
local _, biteCost = nil, ns.Trainer().skills.Bite[2].cost
check("never seen unknown: falls back to the Handbook cost, not 0", biteCost == nil)
services[4][2], costs[4] = "unavailable", 4
GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceCost, units.pet = nil, nil, nil, nil

-- Removing a pet measurement (old River, abandoned).
BeastScoutDB.petStats = {
    Bear = { [7] = { health = 250, armor = 397, name = "River" }, [8] = { health = 268, armor = 478, name = "River" } },
    Cat = { [10] = { health = 289, armor = 708, name = "Shalma" } },
}
local sw = _G.BeastScoutFrame
ns.ToggleUI("stats")
local bear8
for _, row in ipairs(sw.rows) do
    if row._shown and row.text._text and row.text._text:find("Bear level 8", 1, true) then bear8 = row end
end
check("stats rows get a Remove button", bear8 and bear8.way._shown and bear8.way._text == "Remove")
bear8.way._scripts.OnClick(bear8.way)
check("Remove forgets that measurement", BeastScoutDB.petStats.Bear[8] == nil and BeastScoutDB.petStats.Bear[7] ~= nil)
local stillThere = false
for _, row in ipairs(sw.rows) do
    if row._shown and row.text._text:find("Bear level 8", 1, true) then stillThere = true end
end
check("the list refreshes without it", not stillThere)

-- Same from chat.
SlashCmdList.BEASTSCOUT("stats")
SlashCmdList.BEASTSCOUT("forget 1") -- Bear level 7 is now first
check("/beastscout forget N", BeastScoutDB.petStats.Bear == nil and printed[#printed]:find("forgot Bear level 7", 1, true),
    printed[#printed])
SlashCmdList.BEASTSCOUT("find fast")
SlashCmdList.BEASTSCOUT("forget 1")
check("forget only works on stats rows", printed[#printed]:find("run /beastscout stats first", 1, true), printed[#printed])

-- Search results get Go, not Remove.
ns.ToggleUI("bite 2")
check("search rows keep Go", sw.rows[1].way._text == "Go")

-- The game names the passives' spells with their first rank. That name
-- mustn't swallow part of a higher rank: "Faster Attack I" inside
-- "Faster Attack II" read as rank 1 (0.11.0 to 0.13.14).
do
    local spellNames = { [1263099] = "Faster Attack I", [1263113] = "Slower Attack II", [1515] = "Tame Beast" }
    local realInfo = GetSpellInfo
    GetSpellInfo = function(id) return spellNames[id] end
    check("rank dropped from a spell's name", ns.WithoutRank("Faster Attack I") == "Faster Attack"
        and ns.WithoutRank("Schnellerer Angriff III") == "Schnellerer Angriff"
        and ns.WithoutRank("Mine!") == "Mine!")
    local got = {}
    for _, roman in ipairs({ "I", "II", "III", "IV", "V", "VI", "VII" }) do
        local found = {}
        ns.FindAbilities("Faster Attack " .. roman .. " ", found)
        got[#got + 1] = tostring(found["Faster Attack"])
    end
    check("every Faster Attack rank read right", table.concat(got, ",") == "1,2,3,4,5,6,7", table.concat(got, ","))
    local slowGot = {}
    for _, roman in ipairs({ "I", "II", "III" }) do
        local found = {}
        ns.FindAbilities("Slower Attack " .. roman .. " ", found)
        slowGot[#slowGot + 1] = tostring(found["Slower Attack"])
    end
    -- Slower Attack only has ranks I and II, so "III" isn't a rank to read.
    check("every Slower Attack rank read right", table.concat(slowGot, ",") == "1,2,nil", table.concat(slowGot, ","))
    GetSpellInfo = realInfo
end

-- A German client: the game hands back German names everywhere.
local german = { [17253] = "Biss", [16827] = "Klaue", [1742] = "Ducken", [1263099] = "Schnellerer Angriff",
    [1515] = "Wildtier zähmen" }
local englishSpellInfo = GetSpellInfo
GetSpellInfo = function(id) return german[id] end
GetLocale = function() return "deDE" end

check("ability names: German maps to English", ns.EnglishAbility("Biss") == "Bite" and ns.EnglishAbility("Klaue") == "Claw")
check("ability names: English still works", ns.EnglishAbility("Bite") == "Bite")

-- Pet spellbook in German.
units.pet = { name = "Shal'ma", family = "Katze", level = 11, guid = "Pet-0-1-2-3-165189-SHAL" }
petSpells = { { "Biss", "Rang 2" }, { "Klaue", "Rang 1" }, { "Schnellerer Angriff V", "" }, { "Knurren", "Rang 1" } }
local known = ns.PetKnown()
check("German spellbook read", known.Bite == 2 and known.Claw == 1 and known["Faster Attack"] == 5,
    tostring(known.Bite) .. " " .. tostring(known.Claw) .. " " .. tostring(known["Faster Attack"]))

-- A client whose name for a higher passive rank doesn't match its name for
-- rank I (Spanish and Russian tames of Starving Mountain Lion came out with
-- no passive): the passive is found by its icon, the rank from the name's
-- end. Both passives share one icon (132150 in game), so family and swing
-- timer tell them apart.
local petIcons = { [1] = 501, [2] = 132150 }
local realTexture = GetSpellTexture
GetSpellTexture = function(a, book)
    if book then return petIcons[a] end
    return ({ [1263099] = 132150, [1263113] = 132150 })[a], 132150
end
units.pet.speed = 1.2
petSpells = { { "Ducken", "Rang 2" }, { "Ataque veloz VI", "" } }
known = ns.PetKnown()
check("passive by icon: rank from the name's end", known["Faster Attack"] == 6 and known.Cower == 2,
    tostring(known["Faster Attack"]))
petSpells = { { "Ducken", "Rang 2" }, { "Ataque veloz", "Rango 6" } }
check("passive by icon: rank in the subtext", ns.PetKnown()["Faster Attack"] == 6)
petSpells = { { "Ducken", "Rang 2" }, { "Ataque veloz IX", "" } }
known = ns.PetKnown()
check("passive by icon: a rank neither passive has is skipped", known.Cower == 2 and known["Faster Attack"] == nil
    and known["Slower Attack"] == nil)
petSpells = { { "Ducken", "Rang 2" }, { "Ataque veloz II", "" } }
check("passive by icon: a cat's rank II is Faster Attack (only bears get Slower)", ns.PetKnown()["Faster Attack"] == 2)
units.pet.family, units.pet.speed = "Bear", 2.13 -- Slower Attack II under Might of Stormwind
petSpells = { { "Ducken", "Rang 2" }, { "Ataque lento II", "" } }
check("passive by icon: a bear's rank II swinging slow is Slower Attack", ns.PetKnown()["Slower Attack"] == 2)
units.pet.speed = 1.6
check("passive by icon: a bear's rank II swinging fast is Faster Attack", ns.PetKnown()["Faster Attack"] == 2)
units.pet.speed = nil
check("passive by icon: a bear's rank II with no swing timer is left out",
    ns.PetKnown()["Faster Attack"] == nil and ns.PetKnown()["Slower Attack"] == nil)
units.pet.speed = 2.5
petSpells = { { "Ducken", "Rang 2" }, { "Ataque veloz V", "" } }
check("passive by icon: rank V can only be Faster Attack", ns.PetKnown()["Faster Attack"] == 5)
petIcons[2] = 777
check("passive by icon: another icon isn't a passive", ns.PetKnown()["Faster Attack"] == nil)
units.pet.family, units.pet.speed = "Katze", nil
petSpells = { { "Biss", "Rang 2" }, { "Schnellerer Angriff V", "" } }
petIcons = { [1] = 501, [2] = 999 }
check("names still win when they match", ns.PetKnown()["Faster Attack"] == 5)
GetSpellTexture = realTexture

-- Family learned from a beast our data knows (Juvenile Snow Leopard is a Cat).
BeastScoutDB.familyNames = nil
units.mouseover = { name = "Junger Schneeleopard", family = "Katze", level = 6, guid = "Creature-0-1-2-3-1199-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("German family learned from known beast", BeastScoutDB.familyNames and BeastScoutDB.familyNames.Katze == "Cat")
check("tooltip shows the Cat family abilities", text:find("Family: Bite, Claw", 1, true), text)
check("pet family now known too", ns.FamilyOf("pet") == "Cat")

-- Beast Lore in German, including a line whose number isn't a rank.
units.mouseover = { name = "Testkatze", family = "Katze", level = 20, guid = "Creature-0-1-2-3-999777-0000ABCD" }
resetTooltip("mouseover", { { "Klaue (Rang 3)" }, { "Biss verursacht 20 Schaden" } })
ns.ReadBeastLore(tooltip, "mouseover")
local lore = {}
for _, t in ipairs(BeastScoutDB.npcs[999777] and BeastScoutDB.npcs[999777].teaches or {}) do lore[t[1]] = t[2] end
check("German Beast Lore: Klaue (Rang 3) = Claw 3", lore.Claw == 3, tostring(lore.Claw))
check("a number that isn't a real rank is ignored", lore.Bite == nil, tostring(lore.Bite))

-- Beast Training in German.
function GetNumTrainerServices() return 1 end
function GetTrainerServiceInfo() return "Biss", "unavailable", 132278, 8, "Rang 2" end
function GetTrainerServiceCost() return 4 end
ns.ReadBeastTraining()
check("German Beast Training stored under English", ns.Trainer().skills.Bite and ns.Trainer().skills.Bite[2].cost == 4)
-- An icon given as a path, with digits, and no rank text: still rank 1.
function GetTrainerServiceInfo() return "Growl", "available", "Interface\\Icons\\Ability_Pet_02", 1, "" end
ns.ReadBeastTraining()
check("icon path digits aren't a rank", ns.Trainer().skills.Growl and ns.Trainer().skills.Growl[1] ~= nil
    and ns.Trainer().skills.Growl[2] == nil)
GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceCost = nil, nil, nil

-- Zones by map ID, whatever the map is called.
C_Map = { GetBestMapForUnit = function() return 1429 end, GetMapInfo = function() return { name = "Wald von Elwynn" } end }
check("zone by map ID", ns.CurrentZoneName() == "Elwynn Forest")
C_Map = nil

GetSpellInfo = englishSpellInfo
GetLocale = nil
units.pet, units.mouseover = nil, nil

-- /beastscout probe: finds functions by name.
function GetPetFoodTypes() end
C_PetFood = { IsEdible = function() end }
mark = #printed
SlashCmdList.BEASTSCOUT("probe")
local probeText = table.concat(printed, "\n", mark + 1)
check("probe finds food functions", probeText:find("GetPetFoodTypes", 1, true)
    and probeText:find("C_PetFood.IsEdible", 1, true), probeText)
mark = #printed
SlashCmdList.BEASTSCOUT("probe stable")
check("probe takes its own words", printed[mark + 1]:find("probe for stable:", 1, true), printed[mark + 1])
GetPetFoodTypes, C_PetFood = nil, nil

-- Remembered pets: upgrade lines for pets that aren't out, and the My pets view.
-- No Beast Training read yet, so nothing counts as already trainable.
BeastScoutDB.pets = nil
SetTrainer(nil)
local clock = 1800000000
time = function() return clock end
CreateFrame = function(_, name) return UIFake(name) end -- the window fake (defined above)
units.pet = { name = "Shal'ma", family = "Cat", level = 11, guid = "Pet-0-1-2-3-165189-SHAL" }
petSpells = { { "Bite", "Rank 1" }, { "Claw", "Rank 2" }, { "Faster Attack V", "" } }
ns.RememberPet()
units.pet = { name = "River", family = "Bear", level = 8, guid = "Pet-0-1-2-3-165189-RIVER" }
petSpells = { { "Claw", "Rank 1" } }
ns.RememberPet()
check("pets remembered", BeastScoutDB.pets["Shal'ma|Cat"] and BeastScoutDB.pets["River|Bear"]
    and BeastScoutDB.pets["Shal'ma|Cat"].known.Claw == 2)

-- River is out; hovering a Windsong Crawler (Claw 2) helps River, not Shal'ma (has Claw 2).
units.mouseover = { name = "Windsong Crawler", family = "Crab", level = 8, guid = "Creature-0-1-2-3-254588-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("upgrade line for the summoned pet", text:find("Upgrade for River: Claw 2", 1, true), text)
check("no line for a stabled pet that already has it", not text:find("Upgrade for Shal'ma", 1, true), text)

-- A Prowler (Bite 2): useful for both, one line each, with River not even out.
units.pet = nil
units.mouseover = { name = "Prowler", family = "Wolf", level = 9, guid = "Creature-0-1-2-3-118-0000ABCD" }
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("stabled pets get upgrade lines too", text:find("Upgrade for River: Bite 2", 1, true)
    and text:find("Upgrade for Shal'ma: Bite 2", 1, true), text)
clock = clock + 31 * 86400
BeastScoutDB.pets["River|Bear"].seen = clock
resetTooltip("mouseover")
hooked(tooltip)
text = tooltipText()
check("a pet not out for 30 days gets no upgrade lines", text:find("Upgrade for River: Bite 2", 1, true)
    and not text:find("Upgrade for Shal'ma", 1, true), text)
BeastScoutDB.pets["Shal'ma|Cat"].seen = nil
check("nor one remembered before pets had a last-seen time", #ns.UpgradeLines({ { "Bite", 2 } }) == 1)
BeastScoutDB.pets["Shal'ma|Cat"].seen = clock
time = nil

-- My pets view, with Remove.
ns.ToggleUI("pets")
local pw = _G.BeastScoutFrame
local riverRow
for _, row in ipairs(pw.rows) do
    if row._shown and row.text._text and row.text._text:find("River (Bear 8): Claw 1", 1, true) then riverRow = row end
end
check("My pets lists River with its skills", riverRow ~= nil)
check("My pets rows have Remove", riverRow and riverRow.way._text == "Remove")
riverRow.way._scripts.OnClick(riverRow.way)
check("Remove forgets the pet", BeastScoutDB.pets["River|Bear"] == nil and BeastScoutDB.pets["Shal'ma|Cat"] ~= nil)
check("view refreshes after Remove", not pw.rows[2]._shown or not pw.rows[2].text._text:find("River", 1, true))
BeastScoutDB.pets, units.mouseover = nil, nil
check("no pets: My pets explains", ns.Search("pets").error:find("Summon each", 1, true))

-- Food: the item tooltip asks the client whether the summoned pet eats it.
check("food hook installed", hookedItem ~= nil)
units.pet = { name = "Shal'ma", family = "Cat", level = 11, guid = "Pet-0-1-2-3-165189-SHAL" }
local edible = { [117] = true } -- Tough Jerky
C_PetInfo = {
    CanPetEatItem = function(id) assert(type(id) == "number") return edible[id] == true end,
    GetPetFoodTypes = function() return { "Meat", "Fish" } end, -- as seen in game
}
C_Item = { GetItemInfoInstant = function(id) return id, "", "", "", 0, id == 2589 and 7 or 0, 0 end }
local function itemTooltip(id)
    tooltip.lines = {}
    setLine(1, "Item " .. id)
    hookedItem(tooltip, { id = id })
    return tooltipText()
end
text = itemTooltip(117)
check("pet will eat jerky", text:find("Shal'ma will eat this", 1, true), text)
text = itemTooltip(159) -- Refreshing Spring Water
check("pet won't drink water", text:find("Shal'ma won't eat this", 1, true), text)
text = itemTooltip(2589) -- Linen Cloth: not a consumable, no line
check("no food line on non-food", not text:find("eat this", 1, true), text)
-- Food vendors: opening a vendor remembers its food; find food asks which
-- of it the pet out eats.
C_Map, UiMapPoint = mapFake, pointFake
check("find food: none yet explained", ns.Search("food").error:find("no food vendors yet", 1, true))
units.npc = { name = "Innkeeper Belm", guid = "Creature-0-1-2-3-1247-0000ABCD" }
local stock = { { 117, "Tough Jerky" }, { 159, "Refreshing Spring Water" }, { 2589, "Linen Cloth" } }
function GetMerchantNumItems() return #stock end
function GetMerchantItemID(i) return stock[i][1] end
function GetMerchantItemInfo(i) return stock[i][2] end
ns.OnCollectEvent("MERCHANT_SHOW")
runTimers()
local belm = BeastScoutDB.vendors and BeastScoutDB.vendors[1247]
check("vendor remembered with its food and drink, not cloth", belm and #belm.items == 2 and belm.name == "Innkeeper Belm"
    and belm.spot and belm.spot[1] == "Dun Morogh")
local fr = ns.Search("food")
check("find food: vendor with what the pet eats", fr.rows and fr.rows[1].text:find("Innkeeper Belm, Dun Morogh", 1, true)
    and fr.rows[1].text:find(": Tough Jerky", 1, true) and not fr.rows[1].text:find("Water", 1, true), fr.rows and fr.rows[1].text or fr.error)
check("find food: waypoint", fr.rows and fr.rows[1].spot ~= nil)
-- An innkeeper with a dozen foods: the first five, then how many more.
local saveStock, saveEdible = stock, edible
stock, edible = {}, {}
for i = 1, 8 do
    stock[i] = { 5000 + i, "Food " .. i }
    edible[5000 + i] = true
end
ns.ReadMerchant()
local many = ns.Search("food").rows[1].text
check("find food: a long list is cut to five and a count", many:find(": Food 1, Food 2, Food 3, Food 4, Food 5 and 3 more", 1, true)
    and not many:find("Food 6", 1, true), many)
stock, edible = saveStock, saveEdible
ns.ReadMerchant()
edible = {}
check("find food: nothing the pet eats explained", ns.Search("food").error:find("sells food Shal'ma eats", 1, true))
edible = { [117] = true }
stock = { { 2589, "Linen Cloth" } }
ns.ReadMerchant()
check("a vendor that stopped selling food is forgotten", BeastScoutDB.vendors[1247] == nil)
GetMerchantNumItems, GetMerchantItemID, GetMerchantItemInfo, units.npc, BeastScoutDB.vendors = nil, nil, nil, nil, nil
C_Map, UiMapPoint = nil, nil

-- Diet food in your bags: learned from your pets, shown in green on wild beasts.
do
    local GREEN = "|cff40ff40"
    local bag = { 117, 159, 4592, 2589, 117 } -- jerky, water, fish, cloth, jerky again
    local names = { [117] = "Tough Jerky", [159] = "Refreshing Spring Water", [4592] = "Longjaw Mud Snapper" }
    C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end,
        GetContainerItemID = function(b, s) return b == 0 and bag[s] or nil end,
    }
    C_Item.GetItemNameByID = function(id) return names[id] end
    local diet = { "Meat", "Fish" }
    C_PetInfo.GetPetFoodTypes = function() return diet end
    edible = { [117] = true, [4592] = true }
    BeastScoutDB.foodKinds = nil
    -- Start from no shared food kinds; the bundled list grows with every sync.
    ns.FOOD_KINDS = {}
    local function beast(name, family, id)
        units.mouseover = { name = name, family = family, level = 10, guid = "Creature-0-1-2-3-" .. id .. "-0000ABCD" }
        resetTooltip("mouseover")
        hooked(tooltip)
        return tooltipText()
    end
    text = beast("Prowler", "Wolf", 118)
    check("diet food: nothing learned, nothing claimed", text:find("Diet: Meat|r", 1, true)
        and not text:find("Food in your bags", 1, true), text)
    text = beast("Wild Cat", "Cat", 990301)
    check("diet food: a summoned cat answers for wild cats", text:find("Food in your bags: " .. GREEN
        .. "Longjaw Mud Snapper, Tough Jerky|r", 1, true) and not text:find("Water", 1, true), text)
    check("diet food: no kind known, no green word", not text:find(GREEN .. "Meat", 1, true), text)

    ns.LearnBagFood()
    local fk = BeastScoutDB.foodKinds
    check("learned: the cat ate jerky and fish", fk[117].yes.Meat and fk[117].yes.Fish and fk[4592].yes.Fish)
    check("learned: water refused, cloth skipped", fk[159].no.Meat and not fk[159].yes and fk[2589] == nil)
    text = beast("Prowler", "Wolf", 118)
    check("diet food: Meat-or-Fish jerky isn't claimed for a wolf", not text:find("Food in your bags", 1, true), text)

    -- A wolf out (Meat only) pins the jerky to Meat and the fish to Fish.
    units.pet = { name = "Fang", family = "Wolf", level = 12, guid = "Pet-0-1-2-3-118-FANG" }
    diet, edible = { "Meat" }, { [117] = true }
    ns.OnCollectEvent("BAG_UPDATE_DELAYED")
    check("learned: jerky is Meat, the fish is Fish", fk[117].yes.Meat and not fk[117].yes.Fish
        and fk[4592].no.Meat and fk[4592].yes.Fish)
    units.pet = nil
    text = beast("Prowler", "Wolf", 118)
    check("diet food: Meat green for a wolf, with the jerky", text:find("Diet: " .. GREEN .. "Meat|r", 1, true)
        and text:find("Food in your bags: " .. GREEN .. "Tough Jerky|r", 1, true) and not text:find("Snapper", 1, true), text)
    text = beast("Loch Crocolisk", "Crocolisk", 1693)
    check("diet food: both kinds green for a crocolisk", text:find(GREEN .. "Meat|r", 1, true)
        and text:find(GREEN .. "Fish|r", 1, true) and text:find("Longjaw Mud Snapper, Tough Jerky", 1, true), text)
    text = beast("Mistvale Gorilla", "Gorilla", 1108)
    check("diet food: nothing for a gorilla", text:find("Diet: Fungus, Fruit|r", 1, true)
        and not text:find("Food in your bags", 1, true), text)
    -- Answers that don't fit (a cat refusing Meat jerky) start the item over.
    units.pet = { name = "Shal'ma", family = "Cat", level = 11, guid = "Pet-0-1-2-3-165189-SHAL" }
    diet, edible = { "Meat", "Fish" }, { [4592] = true }
    ns.LearnBagFood()
    check("conflicting answers start over", fk[117].yes == nil and fk[117].no.Meat)
    bag = {}
    for i = 1, 5 do bag[i] = 6000 + i; names[6000 + i] = "Food " .. i; edible[6000 + i] = true end
    text = beast("Wild Cat", "Cat", 990301)
    check("diet food: a long list is cut to three and a count", text:find("Food 1, Food 2, Food 3|r", 1, true)
        and text:find("and 2 more", 1, true), text)
    -- Other players' pets: the bundled data and, once two agree, in-game shares.
    BeastScoutDB.foodKinds = nil
    bag = { 117, 4592, 2287 }
    names[2287] = "Haunch of Meat"
    ns.FOOD_KINDS = { [117] = { "Meat" } }
    text = beast("Prowler", "Wolf", 118)
    check("shared food: the bundled kind works with no pet of yours", text:find("Diet: " .. GREEN .. "Meat|r", 1, true)
        and text:find("Food in your bags: " .. GREEN .. "Tough Jerky|r", 1, true), text)
    local f1 = ns.EncodeFood(4592, { yes = { Fish = true, Meat = true }, no = { Meat = true, Fleisch = true } })
    check("food message: English kinds only", f1 == "F1;4592;Fish,Meat;Meat", tostring(f1))
    check("food message: refusals alone aren't sent", ns.EncodeFood(159, { no = { Meat = true } }) == nil)
    check("food message: bad ones rejected", ns.DecodeFood("F1;4592;Fish;Fish") == nil
        and ns.DecodeFood("F1;4592;Fleisch;") == nil and ns.DecodeFood("F1;0;Fish;") == nil
        and ns.DecodeFood("F1;4592;;Fish") == nil and ns.DecodeFood("F1;4592.5;Fish;") == nil)
    local fid, frec = ns.DecodeFood("F1;4592;Fish;Meat")
    check("food message: round trip", fid == 4592 and frec.yes.Fish and frec.no.Meat)
    ns.OnAddonMessage("BeastScout", "F1;4592;Fish;", "GUILD", "Arwen")
    text = beast("Prowler", "Wolf", 118)
    check("shared food: one player's word isn't enough", not text:find("Snapper", 1, true)
        and BeastScoutDB.guildFood[4592].Arwen.yes.Fish, text)
    ns.OnAddonMessage("BeastScout", "F1;4592;Fish,Meat;", "GUILD", "Bob")
    text = beast("Loch Crocolisk", "Crocolisk", 1693)
    check("shared food: two players agreeing count", text:find(GREEN .. "Fish|r", 1, true)
        and text:find("Longjaw Mud Snapper", 1, true), text)
    ns.OnAddonMessage("BeastScout", "F1;117;Fish;", "GUILD", "Arwen")
    ns.OnAddonMessage("BeastScout", "F1;117;Fish;", "GUILD", "Bob")
    text = beast("Prowler", "Wolf", 118)
    check("shared food: disagreeing with the bundled data, the bundled data wins",
        text:find("Tough Jerky", 1, true), text)
    -- What your pets learn is sent, and goes out with everything else.
    local sent = {}
    local saveChat = C_ChatInfo
    C_ChatInfo = { SendAddonMessage = function(_, msg) sent[#sent + 1] = msg end }
    local saveGuild = IsInGuild
    IsInGuild = function() return true end
    units.pet = { name = "Fang", family = "Wolf", level = 12, guid = "Pet-0-1-2-3-118-FANG" }
    diet, edible = { "Meat" }, { [117] = true, [2287] = true }
    ns.LearnBagFood()
    runTimers()
    local sentText = table.concat(sent, "\n")
    check("learning a food shares it", sentText:find("F1;117;Meat;", 1, true)
        and sentText:find("F1;2287;Meat;", 1, true), sentText)
    sent = {}
    ns.LearnBagFood()
    runTimers()
    check("nothing new learned, nothing sent", not table.concat(sent, "\n"):find("F1;", 1, true))
    BeastScoutDB.sharedAt = nil
    ns.ShareAll(true)
    runTimers()
    check("a full share includes foods", table.concat(sent, "\n"):find("F1;117;Meat;", 1, true))
    C_ChatInfo, IsInGuild = saveChat, saveGuild
    units.pet = { name = "Shal'ma", family = "Cat", level = 11, guid = "Pet-0-1-2-3-165189-SHAL" }
    ns.FOOD_KINDS, BeastScoutDB.guildFood = {}, nil
    C_PetInfo.GetPetFoodTypes = function() return { "Meat", "Fish" } end
    C_Container, BeastScoutDB.foodKinds, units.mouseover, C_Item.GetItemNameByID = nil, nil, nil, nil
    edible = { [117] = true }
end

local foods = ns.PetFoodTypes()
check("food types listed", foods[1] == "Fish" and foods[2] == "Meat")
C_PetInfo.GetPetFoodTypes = function() return "Bread" end
check("list-shaped food types too", ns.PetFoodTypes()[1] == "Bread")
C_PetInfo.CanPetEatItem = function() error("bad argument") end
text = itemTooltip(117)
check("a failing client check adds nothing", not text:find("eat this", 1, true), text)
units.pet = nil
C_PetInfo.CanPetEatItem = function() return true end
text = itemTooltip(117)
check("no pet, no food line", not text:find("eat this", 1, true), text)
C_PetInfo, C_Item = nil, nil

-- A confirmed passive beats a stray swing timer reading; an unconfirmed one doesn't.
do
    local yfb = { speed = 2.13, speedSource = "tame", teaches = { { "Claw", 2 }, { "Slower Attack", 2 } }, teachesSource = "tame" }
    local speed, trust, _, note = ns.SpeedOf(yfb)
    check("confirmed Slower Attack II wins over a 2.13 reading", speed == 2.5 and trust == 3 and note == "Slower Attack II",
        tostring(speed))
    local fa4 = { speed = 1.42, speedSource = "tame", teaches = { { "Faster Attack", 4 } }, teachesSource = "tame" }
    check("unconfirmed rank keeps the tame reading", ns.SpeedOf(fa4) == 1.42)
    check("no passive: the tame reading", ns.SpeedOf({ speed = 1.96, speedSource = "tame" }) == 1.96)
end

-- Skills known, none of them a speed passive: the base 2.0.
do
    local saveMine, saveCommunity = BeastScoutDB.npcs, ns.COMMUNITY
    BeastScoutDB.npcs = {
        [990101] = { name = "Gray Fox", family = "Fox", teaches = { { "Bite", 4 } }, teachesSource = "lore" },
        [990102] = { name = "Lore Cat", family = "Cat", teaches = { { "Claw", 3 } }, teachesSource = "lore" },
        [990103] = { name = "Spotted Fox", family = "Fox" },
        [990104] = { name = "Timed Fox", family = "Fox", speed = 1.8, speedSource = "tame", teaches = { { "Bite", 4 } }, teachesSource = "tame" },
    }
    ns.COMMUNITY = { [990102] = { name = "Lore Cat", family = "Cat", teaches = { { "Claw", 3 }, { "Faster Attack", 5 } }, teachesSource = "tame" } }
    local speed, from = ns.PetSpeed(990101)
    check("no speed passive among known skills: 2.0", speed == 2 and from:find("no attack speed skill", 1, true), tostring(from))
    check("a speed passive another source knows wins", ns.PetSpeed(990102) == 1.3, tostring(ns.PetSpeed(990102)))
    check("no skills known: speed stays unknown", ns.PetSpeed(990103) == nil)
    check("a tame's reading beats the guess", ns.PetSpeed(990104) == 1.8)
    BeastScoutDB.npcs, ns.COMMUNITY = saveMine, saveCommunity
end

-- In-game sharing.
do
    local saveCommunity = ns.COMMUNITY
    ns.COMMUNITY = {}
    local r = { name = "Snow Leopard", family = "Cat", levelMin = 7, levelMax = 8, speed = 1.3,
        speedSource = "tame", teaches = { { "Bite", 1 }, { "Faster Attack", 5 } }, teachesSource = "tame",
        zones = { "Dun Morogh" }, spots = { { "Dun Morogh", 41.2, 50 } } }
    local msg = ns.EncodeRecord(1201, r)
    check("record fits one message", msg and #msg < 255, msg)
    local id, rep = ns.DecodeRecord(msg)
    check("record round trip", id == 1201 and rep.family == "Cat" and rep.speed == 1.3 and rep.source == "tame"
        and rep.teaches[2][1] == "Faster Attack" and rep.teaches[2][2] == 5 and rep.spot[2] == 41.2
        and rep.levelMin == 7 and rep.levelMax == 8, msg)
    check("seen-only speed isn't sent", ns.EncodeRecord(1, { name = "X", family = "Cat", speed = 2, speedSource = "seen" }) == nil)
    check("junk rejected: unknown ability", ns.DecodeRecord("R1;5;X;Cat;1;2;t;;Lasers3;") == nil)
    check("junk rejected: rank it doesn't have", ns.DecodeRecord("R1;5;X;Cat;1;2;t;;Bite20;") == nil)
    check("junk rejected: unknown family", ns.DecodeRecord("R1;5;X;Dragon;1;2;t;;Bite1;") == nil)
    check("junk rejected: other version", ns.DecodeRecord("R9;5;X;Cat;1;2;t;;Bite1;") == nil)
    check("unknown zone dropped, record kept", select(2, ns.DecodeRecord("R1;5;X;Cat;1;2;t;;Bite1;Mars,1,2")).spot == nil)

    -- Faster Attack ranks: versions before 0.13.15 read II and III a rank low
    -- and IV as V, and send ten fields; ours add an eleventh, "2".
    check("sent with the rank field", msg:sub(-2) == ";2", msg)
    local saveHandbook = ns.HANDBOOK
    ns.HANDBOOK = { [3415] = { teaches = { { "Faster Attack", 3 } } }, [3425] = { teaches = { { "Faster Attack", 4 } } },
        [2960] = { teaches = { { "Faster Attack", 5 } } } }
    local function heard(m) local _, rep = ns.DecodeRecord(m) return rep.teaches[1][2], rep.speed end
    local r2, s2 = heard("R1;3415;Savannah Huntress;Cat;11;12;t;;Faster Attack2;")
    check("old sender: a 2 was III", r2 == 3 and s2 == 1.5, tostring(r2) .. " " .. tostring(s2))
    check("old sender: a 5 the Handbook calls IV", heard("R1;3425;Savannah Prowler;Cat;14;15;t;;Faster Attack5;") == 4)
    check("old sender: a 5 the Handbook calls V stays", heard("R1;2960;Prairie Wolf Alpha;Wolf;9;10;t;;Faster Attack5;") == 5)
    check("new sender: taken as is", heard("R1;3415;Savannah Huntress;Cat;11;12;t;;Faster Attack2;;2") == 2)

    -- Saved data from before: translated once.
    local saveNpcs, saveReports, saveScale = BeastScoutDB.npcs, BeastScoutDB.guildReports, BeastScoutDB.rankScale
    BeastScoutDB.npcs = { [3415] = { name = "Savannah Huntress", family = "Cat", teachesSource = "tame", speedSource = "tame",
        speed = 1.6, teaches = { { "Faster Attack", 2 } } } }
    BeastScoutDB.guildReports = { [3425] = { Hobbit = { name = "Savannah Prowler", family = "Cat", source = "tame",
        speed = 1.3, teaches = { { "Faster Attack", 5 } } } } }
    BeastScoutDB.rankScale = nil
    ns.FixOldRankData()
    ns.FixOldRankData()
    check("saved tame translated once", BeastScoutDB.npcs[3415].teaches[1][2] == 3 and BeastScoutDB.npcs[3415].speed == 1.5,
        tostring(BeastScoutDB.npcs[3415].teaches[1][2]))
    check("saved report translated", BeastScoutDB.guildReports[3425].Hobbit.teaches[1][2] == 4)
    BeastScoutDB.npcs, BeastScoutDB.guildReports, BeastScoutDB.rankScale = saveNpcs, saveReports, saveScale
    ns.HANDBOOK = saveHandbook

    -- Receiving: two guildmates agree, one lore report disagrees.
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    local function lore(list) return "R1;1201;Snow Leopard;Cat;9;9;l;;" .. list .. ";Dun Morogh,60,40" end
    ns.OnAddonMessage("BeastScout", msg, "GUILD", "Arwen-Realm")
    ns.OnAddonMessage("BeastScout", msg, "GUILD", "Boromir")
    ns.OnAddonMessage("BeastScout", lore("Bite2"), "GUILD", "Celeborn")
    ns.OnAddonMessage("BeastScout", lore("Claw9"), "WHISPER", "Denethor")
    ns.OnAddonMessage("Other", msg, "GUILD", "Eowyn")
    local g = BeastScoutDB.guild[1201]
    check("tame beats lore, counted per player", g and g.teachesSource == "tame" and g.teachesReports == 2
        and g.teaches[1][2] == 1, g and g.teachesSource)
    check("levels widen, spots merge", g.levelMin == 7 and g.levelMax == 9 and #g.spots == 2)
    check("whispers and other prefixes ignored", BeastScoutDB.guildReports[1201].Denethor == nil
        and BeastScoutDB.guildReports[1201].Eowyn == nil)
    check("realm stripped from sender", BeastScoutDB.guildReports[1201].Arwen ~= nil)
    ns.OnAddonMessage("BeastScout", msg, "GUILD", "Arwen")
    check("same player again replaces, not adds", BeastScoutDB.guild[1201].teachesReports == 2)
    units.player = units.player or {}
    units.player.name = "Sylvia"
    ns.OnAddonMessage("BeastScout", lore("Bite2"), "GUILD", "Sylvia-Realm")
    check("own messages ignored", BeastScoutDB.guildReports[1201].Sylvia == nil)

    -- Tooltip lookups use it, labelled guild, under your own notes.
    BeastScoutDB.npcs[1201] = nil
    local speed, from = ns.Lookup(1201, ns.SpeedOf)
    check("shared data on tooltips", speed == 1.3 and from:find("shared, tamed x2", 1, true), from)
    ns.COMMUNITY[1201] = { name = "Snow Leopard", family = "Cat", teaches = { { "Bite", 1 } }, teachesSource = "lore" }
    local _, from2 = ns.Lookup(1201, ns.TeachesOf)
    check("shared tame beats community lore", from2:find("shared", 1, true), from2)
    ns.COMMUNITY[1201].teachesSource = "tame"
    _, from2 = ns.Lookup(1201, ns.TeachesOf)
    check("community wins a tie", from2:find("players", 1, true), from2)
    ns.COMMUNITY[1201] = nil
    local found = false
    for _, row in ipairs(ns.Search("bite 1", 50).rows or {}) do found = found or row.text:find("Snow Leopard", 1, true) ~= nil end
    check("find sees guild beasts", found)
    check("export leaves guild data out", not table.concat(ns.ExportLines(), " "):find("1201", 1, true))

    -- Sending: queued, one at a time, to guild and group.
    local sent = {}
    C_ChatInfo = { SendAddonMessage = function(prefix, m, channel) sent[#sent + 1] = { prefix, m, channel } end }
    IsInGuild, IsInGroup = function() return true end, function() return true end
    BeastScoutDB.npcs[1201] = r
    ns.QueueShare(1201)
    ns.QueueShare(1201)
    runTimers()
    check("new finding sent to guild and party, once each", #sent == 2 and sent[1][3] == "GUILD"
        and sent[2][3] == "PARTY" and sent[1][1] == "BeastScout" and sent[1][2] == msg, #sent)
    sent = {}
    BeastScoutDB.sharedAt = nil
    check("daily share sends everything", ns.ShareAll() >= 1)
    runTimers()
    local n = #sent
    check("daily share only once a day", ns.ShareAll() == 0 and n >= 1)
    check("sharing off", ns.ToggleSharing() == false)
    sent = {}
    ns.QueueShare(1201)
    runTimers()
    ns.OnAddonMessage("BeastScout", lore("Bite2"), "GUILD", "Faramir")
    check("off: nothing sent or taken", #sent == 0 and BeastScoutDB.guildReports[1201].Faramir == nil)
    ns.ToggleSharing()
    -- A non-hunter with anyClass on: hears shares; its own records go out passed on.
    ns.NOT_HUNTER = true
    sent = {}
    ns.QueueShare(1201)
    runTimers()
    ns.OnAddonMessage("BeastScout", lore("Bite2"), "GUILD", "Faramir")
    check("not a hunter: own record sent as passed on", #sent == 2 and sent[1][2]:sub(1, 3) == "P1;", sent[1] and sent[1][2])
    check("not a hunter: shares still taken", BeastScoutDB.guildReports[1201].Faramir ~= nil)
    sent = {}
    BeastScoutDB.sharedAt = nil
    BeastScoutDB.petStats = { Cat = { [20] = { health = 500, armor = 600, time = 1 } } }
    BeastScoutDB.foodKinds = { [117] = { Meat = "ate" } }
    ns.ShareAll()
    runTimers()
    local dataOut = false
    for _, s in ipairs(sent) do dataOut = dataOut or s[2]:find("^S1;") or s[2]:find("^F1;") or s[2]:find("^R1;") end
    check("not a hunter: no pet stats, food or first-hand records sent", #sent >= 1 and not dataOut, #sent)
    BeastScoutDB.petStats, BeastScoutDB.foodKinds, BeastScoutDB.sharedAt = nil, nil, nil
    ns.NOT_HUNTER = nil
    ns.ForgetGuildData()
    check("forget guild data", next(BeastScoutDB.guild) == nil)
    C_ChatInfo, IsInGuild, IsInGroup = nil, nil, nil
    BeastScoutDB.npcs[1201], BeastScoutDB.sharedAt = nil, nil
    ns.COMMUNITY = saveCommunity
end

-- /beastscout channeltest: join, send, hear it back, leave.
do
    local left
    GetTime = GetTime or function() return 0 end
    JoinTemporaryChannel = function() return 1, "BeastScoutData" end
    GetChannelName = function(name) return name == "BeastScoutDataTest" and 5 or 0 end
    LeaveChannelByName = function(name) left = name end
    C_ChatInfo = { SendAddonMessage = function(prefix, m, kind, target)
        ns.OnAddonMessage(prefix, m, kind, "Sylvia-Realm", nil, nil, nil, "BeastScoutDataTest")
        return 0
    end }
    local mark = #printed
    SlashCmdList.BEASTSCOUT("channeltest")
    runTimers()
    local out = table.concat(printed, " ", mark + 1)
    check("channel test hears its own message", out:find("Channel sharing works!", 1, true), out)
    check("channel test leaves the channel", left == "BeastScoutDataTest" and out:find("left the test channel", 1, true), out)
    check("channel test ping isn't taken as data", not (BeastScoutDB.guildReports or {})[0])
    -- Nothing comes back: says so.
    C_ChatInfo = { SendAddonMessage = function() return 9 end }
    mark = #printed
    SlashCmdList.BEASTSCOUT("channeltest")
    runTimers()
    out = table.concat(printed, " ", mark + 1)
    check("channel test reports silence", out:find("nothing came back", 1, true) and out:find("send -> 9", 1, true), out)
    JoinTemporaryChannel, GetChannelName, LeaveChannelByName, C_ChatInfo = nil, nil, nil, nil
end

-- Server-wide sharing over the BeastScoutData channel.
do
    local realTime = time
    time = function() return 100000 end
    local sent = {}
    local joined
    JoinTemporaryChannel = function(name) joined = name end
    -- /1 is free at first (General not joined yet): ours must not take it.
    local generalIn = false
    local function ChannelSlot(name)
        if name == 1 then return generalIn and 1 or 0 end
        return (joined == name and name == "BeastScoutData") and 7 or 0
    end
    GetChannelName = ChannelSlot
    C_ChatInfo = { SendAddonMessage = function(prefix, m, kind, target) sent[#sent + 1] = { m, kind, target } end }
    IsInGuild = function() return true end
    BeastScoutDB.sharedAt = nil
    ns.JoinShareChannel()
    local pendingJoin = #timers
    timers[1]()
    table.remove(timers, 1)
    check("waits while channel /1 is free", joined == nil and pendingJoin == 1 and #timers == 1)
    ns.JoinShareChannel()
    check("one wait at a time", #timers == 1)
    generalIn = true
    timers[1]()
    table.remove(timers, 1)
    check("joins once General has /1", joined == "BeastScoutData")
    runTimers()
    joined = nil
    sent = {}
    -- Ours landed on /1 anyway (General left in between): it gives it back.
    local gaveBack
    JoinTemporaryChannel = function(name) joined = name end
    GetChannelName = function(name)
        if name == 1 then return 1 end
        return (joined == name and name == "BeastScoutData") and 1 or 0
    end
    LeaveChannelByName = function(name) gaveBack = name; joined = nil end
    ns.JoinShareChannel()
    timers[1]()
    table.remove(timers, 1)
    check("gives /1 back when it took it", gaveBack == "BeastScoutData" and joined == nil)
    LeaveChannelByName = nil
    GetChannelName = ChannelSlot
    runTimers()
    check("and joins again on a later try", joined == "BeastScoutData")
    -- /1 never taken: help says it waits, then gives up, then tries again on a zone change.
    joined = nil
    generalIn = false
    ns.JoinShareChannel()
    check("help says it waits for General", ns.ShareStatus():find("waiting for General", 1, true), ns.ShareStatus())
    runTimers()
    check("gives up after a while", joined == nil and #timers == 0)
    check("help says it gave up and when it retries",
        ns.ShareStatus():find("tries again when you change zones", 1, true), ns.ShareStatus())
    generalIn = true
    ns.RetryShareChannel()
    runTimers()
    check("tries again on a zone change", joined == "BeastScoutData")
    ns.RetryShareChannel()
    check("zone retry does nothing once joined", #timers == 0)
    joined = nil
    sent = {}
    BeastScoutDB.sharedAt = nil
    BeastScoutDB.npcs[1201] = { name = "Snow Leopard", family = "Cat", levelMin = 7, levelMax = 8,
        teaches = { { "Bite", 1 } }, teachesSource = "tame" }
    ns.JoinShareChannel()
    runTimers()
    check("joins the sharing channel", joined == "BeastScoutData")
    check("says hello on the channel", sent[1] and sent[1][1] == "HI;1" and sent[1][2] == "CHANNEL" and sent[1][3] == 7,
        sent[1] and sent[1][1])
    local onChannel, onGuild = 0, 0
    for _, m in ipairs(sent) do
        if m[2] == "CHANNEL" and m[1]:find("^R1;1201;") then onChannel = onChannel + 1 end
        if m[2] == "GUILD" then onGuild = onGuild + 1 end
    end
    check("shares everything on the channel, not also to the guild", onChannel == 1 and onGuild == 0, onChannel .. "/" .. onGuild)

    -- Receiving: our channel yes, any other channel no.
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    local rec = "R1;1201;Snow Leopard;Cat;7;8;t;;Bite1;"
    ns.OnAddonMessage("BeastScout", rec, "CHANNEL", "Legolas", nil, nil, nil, "BeastScoutData")
    ns.OnAddonMessage("BeastScout", rec, "CHANNEL", "Gimli", nil, nil, nil, "Trade")
    check("takes records from the sharing channel", BeastScoutDB.guildReports[1201].Legolas ~= nil)
    check("ignores the same prefix on other channels", BeastScoutDB.guildReports[1201].Gimli == nil)

    -- Catch-up replies: always with few players around, rarely with many.
    local realRandom = math.random
    math.random = function(a, b) if a then return a end return 0.5 end
    sent = {}
    BeastScoutDB.sharedAt = nil
    ns.OnAddonMessage("BeastScout", "HI;1", "CHANNEL", "Frodo", nil, nil, nil, "BeastScoutData")
    runTimers()
    check("few players: answers a hello", #sent >= 1, #sent)
    for i = 1, 40 do ns.OnAddonMessage("BeastScout", "R1;1;X;Cat;1;1;t;;Bite1;", "CHANNEL", "Hobbit" .. i, nil, nil, nil, "BeastScoutData") end
    check("counts players heard from", ns.SharePeers() >= 40, ns.SharePeers())
    runTimers()
    sent = {}
    BeastScoutDB.sharedAt = nil
    ns.OnAddonMessage("BeastScout", "HI;1", "CHANNEL", "Sam", nil, nil, nil, "BeastScoutData")
    runTimers()
    check("many players: a hello usually gets no answer from us", #sent == 0, #sent)
    math.random = realRandom
    -- And never more than once per 20 minutes, however many hellos.
    sent = {}
    BeastScoutDB.sharedAt = time()
    check("no second full share within 20 minutes", ns.ShareAll() == 0)

    -- Each beast keeps the newest 10 players' reports.
    BeastScoutDB.guildReports[1201] = {}
    for i = 1, 12 do
        ns.ReceiveRecord("Ranger" .. i, "R1;1201;Snow Leopard;Cat;7;" .. (7 + i % 3) .. ";t;;Bite1;")
        BeastScoutDB.guildReports[1201]["Ranger" .. i].time = i
    end
    local count = 0
    for _ in pairs(BeastScoutDB.guildReports[1201]) do count = count + 1 end
    check("at most 10 reports per beast", count == 10, count)
    -- The same report again doesn't count against the sender's limit.
    local before = BeastScoutDB.guildReports[1201].Ranger12.raw
    check("a repeated report is recognised", ns.ReceiveRecord("Ranger12", before) == true)

    check("status names the channel", ns.ShareStatus():find("channel 7. BeastScoutData", 1, true), ns.ShareStatus())
    check("status without a realm name leaves it out", not ns.ShareStatus():find("Virtual realm", 1, true))
    GetNormalizedRealmName = function() return "CAMWOWUS1Realm3PvE" end
    check("status names the virtual realm", ns.ShareStatus():find("Virtual realm right now: CAMWOWUS1Realm3PvE", 1, true),
        ns.ShareStatus())
    -- Since Forever build 71037 the realm functions can return "" (seen by other addons).
    GetNormalizedRealmName = function() return "" end
    check("an empty realm name is no realm", not ns.ShareStatus():find("Virtual realm", 1, true), ns.ShareStatus())
    GetNormalizedRealmName = nil
    GetUnitName = function(_, full) return full and "Sylvia-" or "Sylvia" end
    check("your own echo with an empty realm is still you", ns.IsMe("Sylvia-") and ns.IsMe("Sylvia"))
    GetUnitName = nil
    -- Your own echo, sent with a surname the client's UnitName doesn't include.
    units.player = units.player or {}
    units.player.name = "Sylvia"
    GetUnitName = function(_, full) return full and "Sylvia Featherstep" or "Sylvia" end -- as Forever returned them
    ns.OnAddonMessage("BeastScout", rec, "CHANNEL", "Sylvia Featherstep", nil, nil, nil, "BeastScoutData")
    check("own echo with a surname is ignored", BeastScoutDB.guildReports[1201]["Sylvia Featherstep"] == nil)
    check("IsMe: other players aren't you", not ns.IsMe("Sylvanas") and not ns.IsMe("Legolas")
        and not ns.IsMe("Sylvia Moonbrook") and ns.IsMe("Sylvia-Realm") and ns.IsMe("sylvia featherstep"))
    -- Echoes saved by the older version are cleaned up at startup.
    BeastScoutDB.guildReports[1201]["Sylvia Featherstep"] = { name = "Snow Leopard", family = "Cat",
        teaches = { { "Bite", 1 } }, source = "tame", time = 1 }
    ns.StartSharing({ RegisterEvent = function() end })
    check("old own echoes forgotten at startup", BeastScoutDB.guildReports[1201]["Sylvia Featherstep"] == nil)
    GetUnitName = nil
    -- Sharing off leaves the channel.
    local left
    LeaveChannelByName = function(name) left = name end
    ns.ToggleSharing()
    check("sharing off leaves the channel", left == "BeastScoutData")
    ns.ToggleSharing()
    JoinTemporaryChannel, GetChannelName, LeaveChannelByName, C_ChatInfo, IsInGuild = nil, nil, nil, nil, nil
    check("status without the channel says so", ns.ShareStatus():find("not in the BeastScoutData channel yet", 1, true))
    BeastScoutDB.npcs[1201], BeastScoutDB.sharedAt = nil, nil
    ns.ForgetGuildData()
    time = realTime
end

-- Passing on agreed data.
do
    local realTime = time
    time = function() return 200000 end
    local saveCommunity = ns.COMMUNITY
    ns.COMMUNITY = {}
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    local rec = "R1;1201;Snow Leopard;Cat;7;8;t;;Bite1,Faster Attack5;Dun Morogh,41,50"
    ns.ReceiveRecord("Arwen", rec)
    ns.ReceiveRecord("Boromir", rec)
    check("two players agree: counted as 2", BeastScoutDB.guild[1201].teachesReports == 2)

    -- Our catch-up passes it on, marked P1.
    local sent = {}
    C_ChatInfo = { SendAddonMessage = function(_, m, kind) sent[#sent + 1] = m end }
    IsInGuild = function() return true end
    BeastScoutDB.sharedAt = nil
    ns.ShareAll()
    runTimers()
    local passedMsg
    for _, m in ipairs(sent) do if m:find("^P1;1201;") then passedMsg = m end end
    check("agreed beast is passed on", passedMsg ~= nil, table.concat(sent, " | "))

    -- A lone report isn't passed on, and neither is passed-on data.
    BeastScoutDB.guildReports[1196] = {}
    ns.ReceiveRecord("Gollum", "R1;1196;Ice Claw Bear;Bear;9;9;t;;Claw2;")
    ns.ReceiveRecord("Faramir", "P1;1197;Winter Wolf;Wolf;9;9;t;;Bite2;")
    ns.ReceiveRecord("Eowyn", "P1;1197;Winter Wolf;Wolf;9;9;t;;Bite2;")
    sent = {}
    BeastScoutDB.sharedAt = nil
    ns.ShareAll()
    runTimers()
    local lone, again = false, false
    for _, m in ipairs(sent) do
        if m:find("^P1;1196;") then lone = true end
        if m:find("^P1;1197;") then again = true end
    end
    check("a lone report isn't passed on", not lone)
    check("passed-on data isn't passed on again", not again)

    -- Receiving passed-on data: kept per passer, labelled, ranked below first-hand.
    check("passed-on report kept apart", BeastScoutDB.guildReports[1197]["~Faramir"] ~= nil
        and BeastScoutDB.guildReports[1197]["~Faramir"].passed == true)
    local g = BeastScoutDB.guild[1197]
    check("passed-on only: no player count, marked passed on", g.teachesReports == nil and g.teachesPassedOn == true)
    local _, from = ns.Lookup(1197, ns.TeachesOf)
    check("tooltip says passed on", from and from:find("shared, passed on", 1, true), from)
    ns.COMMUNITY[1197] = { name = "Winter Wolf", family = "Wolf", teaches = { { "Bite", 1 } }, teachesSource = "lore" }
    _, from = ns.Lookup(1197, ns.TeachesOf)
    check("passed-on tame still beats bundled Beast Lore", from:find("passed on", 1, true), from)
    ns.COMMUNITY[1197].teachesSource = "tame"
    _, from = ns.Lookup(1197, ns.TeachesOf)
    check("bundled tame beats passed-on tame", from:find("players", 1, true), from)
    ns.COMMUNITY[1197] = nil

    -- Outvoting: two players who saw it beat three who only passed something else on.
    BeastScoutDB.guildReports[1198] = {}
    ns.ReceiveRecord("Merry", "R1;1198;Ridge Stalker;Cat;9;9;l;;Claw2;")
    ns.ReceiveRecord("Pippin", "R1;1198;Ridge Stalker;Cat;9;9;l;;Claw2;")
    for _, who in ipairs({ "Fake1", "Fake2", "Fake3" }) do
        ns.ReceiveRecord(who, "P1;1198;Ridge Stalker;Cat;9;9;l;;Claw3;")
    end
    check("first-hand players outvote passed-on reports", BeastScoutDB.guild[1198].teaches[1][2] == 2,
        BeastScoutDB.guild[1198].teaches[1][2])
    -- A tame counts more than a Beast Lore, but one can't outvote two players.
    ns.ReceiveRecord("Sam", "R1;1198;Ridge Stalker;Cat;9;9;t;;Claw1;")
    check("one tame doesn't outvote two players' Beast Lore", BeastScoutDB.guild[1198].teaches[1][2] == 2)
    ns.ReceiveRecord("Rosie", "R1;1198;Ridge Stalker;Cat;9;9;t;;Claw1;")
    check("two tames beat two Beast Lores", BeastScoutDB.guild[1198].teaches[1][2] == 1)

    -- When a beast's list is full, passed-on reports go first.
    BeastScoutDB.guildReports[1199] = {}
    ns.ReceiveRecord("Old", "P1;1199;Frost Leopard;Cat;9;9;t;;Bite1;")
    for i = 1, 10 do ns.ReceiveRecord("Hunter" .. i, "R1;1199;Frost Leopard;Cat;9;9;t;;Bite1;") end
    check("full list drops passed-on reports first", BeastScoutDB.guildReports[1199]["~Old"] == nil
        and BeastScoutDB.guildReports[1199].Hunter1 ~= nil)

    -- A full list of first-hand reports: a passed-on one is turned away.
    BeastScoutDB.guildReports[1195] = {}
    for i = 1, 10 do ns.ReceiveRecord("Seer" .. i, "R1;1195;Frost Cat;Cat;9;9;t;;Bite1;") end
    check("passed-on report can't push out first-hand ones",
        ns.ReceiveRecord("Faker", "P1;1195;Frost Cat;Cat;9;9;t;;Bite3;") == false
        and BeastScoutDB.guildReports[1195]["~Faker"] == nil and BeastScoutDB.guildReports[1195].Seer1 ~= nil)

    -- A speed heard only second-hand: marked passed on, trusted less.
    BeastScoutDB.guildReports[1194] = {}
    ns.ReceiveRecord("Rumor", "P1;1194;Ice Cat;Cat;9;9;t;;Bite1;")
    local g4 = BeastScoutDB.guild[1194]
    check("passed-on speed: marked, no player count",
        g4.speed == 2.0 and g4.speedPassedOn == true and g4.speedReports == nil)
    local _, sfrom = ns.Lookup(1194, ns.SpeedOf)
    check("passed-on speed labelled passed on", sfrom and sfrom:find("passed on", 1, true), sfrom)

    -- A tame's speed comes from its passive, never the sender's swing timer
    -- (older versions sent one, haste buffs included).
    BeastScoutDB.guildReports[1193] = {}
    ns.ReceiveRecord("Ann", "R1;1193;Snow Cat;Cat;9;9;t;1.7;Bite2;")
    check("a sent swing timer is ignored", BeastScoutDB.guildReports[1193].Ann.speed == 2.0)
    local p = ns.PassOnRecord(1193)
    check("pass on: nothing from one player", p == nil)
    ns.ReceiveRecord("Bob", "R1;1193;Snow Cat;Cat;9;9;t;;Bite2;")
    p = ns.PassOnRecord(1193)
    check("pass on: two tames agree on teaches and speed", p and p.teaches and p.speed == 2.0)
    BeastScoutDB.guildReports[1190] = {}
    ns.ReceiveRecord("Lo", "R1;1190;Lore Cat;Cat;9;9;l;1.5;Bite2;")
    check("Beast Lore reports carry no speed", BeastScoutDB.guildReports[1190].Lo.speed == nil)

    -- Your own Beast Lore vs other players' tames.
    BeastScoutDB.npcs[1192] = { name = "Rock Cat", family = "Cat", teaches = { { "Bite", 2 } }, teachesSource = "lore" }
    BeastScoutDB.guildReports[1192] = {}
    ns.ReceiveRecord("Dee", "R1;1192;Rock Cat;Cat;9;9;t;;Bite1;")
    local t5, from5 = ns.Lookup(1192, ns.TeachesOf)
    check("one shared tame doesn't beat your own Beast Lore", t5[1][2] == 2 and from5:find("you", 1, true), from5)
    ns.ReceiveRecord("Eli", "R1;1192;Rock Cat;Cat;9;9;t;;Bite1;")
    t5, from5 = ns.Lookup(1192, ns.TeachesOf)
    check("two players' shared tame beats your own Beast Lore", t5[1][2] == 1 and from5:find("shared", 1, true), from5)
    BeastScoutDB.npcs[1192].teachesSource = "tame"
    t5, from5 = ns.Lookup(1192, ns.TeachesOf)
    check("your own tame beats a shared tame", t5[1][2] == 2 and from5:find("you", 1, true), from5)
    BeastScoutDB.npcs[1192] = nil

    -- Name and family by majority: one newer odd report can't change them.
    BeastScoutDB.guildReports[1189] = {}
    ns.ReceiveRecord("Eli", "R1;1189;Black Bear;Bear;9;9;t;;Claw1;")
    ns.ReceiveRecord("Fay", "R1;1189;Black Bear;Bear;9;9;t;;Claw1;")
    time = function() return 300000 end
    ns.ReceiveRecord("Odd", "R1;1189;Black Cat;Cat;9;9;t;;Claw1;")
    time = function() return 200000 end
    check("one newer report can't change a beast's family",
        BeastScoutDB.guild[1189].family == "Bear" and BeastScoutDB.guild[1189].name == "Black Bear")

    -- Receiving before anything set up the shared tables doesn't error.
    BeastScoutDB.guild, BeastScoutDB.guildReports = nil, nil
    check("receive works with no shared data yet",
        pcall(ns.ReceiveRecord, "Gil", "R1;1188;Hill Cat;Cat;9;9;t;;Bite1;") and BeastScoutDB.guild[1188] ~= nil)

    C_ChatInfo, IsInGuild = nil, nil
    BeastScoutDB.sharedAt = nil
    ns.ForgetGuildData()
    ns.COMMUNITY = saveCommunity
    time = realTime
end

-- After a game patch: one notice per new interface number.
do
    local toc = io.open("BeastScout.toc"):read("a")
    check("BUILT_FOR matches the .toc", tonumber(toc:match("## Interface: (%d+)")) == ns.BUILT_FOR)
    check("same interface: no notice", ns.CheckInterface() == false)
    local realBuild = GetBuildInfo
    GetBuildInfo = function() return "1.61.0", "0", "", 16100 end
    BeastScoutDB.warnedInterface = nil
    local mark = #printed
    check("new interface: notice", ns.CheckInterface() == true
        and printed[mark + 1]:find("interface 16100, but BeastScout was built for 16001", 1, true), printed[mark + 1])
    check("only once per interface", ns.CheckInterface() == false)
    GetBuildInfo = realBuild
    BeastScoutDB.warnedInterface = nil
end

local out = io.open("tests/export_sample.lua", "w")
out:write(table.concat(lines, "\n") .. "\n")
out:close()

-- Forever's zones, and the second Zephras Isle map.
check("new zones known", ns.ZoneName(2548) == "Riverglades" and ns.ZoneName(2652) == "Shen'dralas"
    and ns.ZONE_MAP_IDS["Mount Hyjal"] == 2482)
check("both Zephras Isle maps", ns.ZoneName(2521) == "Zephras Isle" and ns.ZoneName(2665) == "Zephras Isle"
    and ns.ZONE_MAP_IDS["Zephras Isle"] == 2521)

-- A share in another language: the list shows the English name, and the
-- shared name still finds it.
do
    BeastScoutDB.guild = BeastScoutDB.guild or {}
    BeastScoutDB.guild[3810] = { name = "Oso viejo de Vallefresno", family = "Bear", levelMin = 25, levelMax = 26,
        teaches = { { "Claw", 4 } }, teachesSource = "tame" }
    local mark = #printed
    SlashCmdList.BEASTSCOUT("find oso viejo")
    local found = table.concat(printed, "\n", mark + 1)
    check("a Spanish share is listed by its English name", found:find("Elder Ashenvale Bear", 1, true)
        and not found:find("Oso viejo de Vallefresno (", 1, true), found)
    BeastScoutDB.guild[3810] = nil
end

-- Fixes from the full review ------------------------------------------------------
do
    -- Shares: an ID the saved file couldn't load back, and escape codes in names.
    check("share: infinite NPC ID rejected", ns.DecodeRecord("R1;1e999;X;Wolf;1;2;t;;Bite1;") == nil)
    check("share: huge NPC ID rejected", ns.DecodeRecord("R1;99999999999;X;Wolf;1;2;t;;Bite1;") == nil)
    local _, rep = ns.DecodeRecord("R1;5;|TInterface\\x:0|tFake;Cat;1;2;t;;Bite1;")
    check("share: escape codes stripped from names", rep and not rep.name:find("|", 1, true), rep and rep.name)

    -- A tame that's interrupted, then your old pet called back: not recorded.
    local realChannel = UnitChannelInfo
    local function tryTame(id, endEvent, channeling)
        units.target = { name = "Fail Wolf", family = "Wolf", level = 10, guid = "Creature-0-1-2-3-" .. id .. "-0000ABCD" }
        ns.OnCollectEvent("PLAYER_TARGET_CHANGED")
        units.pet = nil
        ns.OnCollectEvent("UNIT_SPELLCAST_SENT", "player", "Fail Wolf", "cast-fail", 1515)
        if channeling then UnitChannelInfo = function() return "Tame Beast" end end
        ns.OnCollectEvent(endEvent, "player", "cast-fail", 1515)
        UnitChannelInfo = realChannel
        units.pet = { name = "Old Wolf", family = "Wolf", level = 30, guid = "Pet-0-1-2-3-555-OLD" }
        petSpells = { { "Bite", "Rank 4" } }
        ns.OnCollectEvent("UNIT_PET", "player")
        runTimers()
        units.pet, units.target = nil, nil
        return BeastScoutDB.npcs[id] and BeastScoutDB.npcs[id].teaches
    end
    check("interrupted tame: old pet not recorded", tryTame(990201, "UNIT_SPELLCAST_INTERRUPTED") == nil)
    check("failed tame: old pet not recorded", tryTame(990202, "UNIT_SPELLCAST_FAILED") == nil)
    check("FAILED from a key press mid-channel keeps the tame", tryTame(990203, "UNIT_SPELLCAST_FAILED", true) ~= nil)

    -- A secret level (in combat) is skipped, not compared.
    local realSecret = issecretvalue
    issecretvalue = function(v) return v == 77 end
    units.mouseover = { name = "Secret Cat", family = "Cat", level = 77, guid = "Creature-0-1-2-3-990204-0000ABCD" }
    local ok = pcall(ns.Observe, "mouseover")
    issecretvalue = realSecret
    check("secret level: no error, no level saved", ok and BeastScoutDB.npcs[990204] and BeastScoutDB.npcs[990204].levelMin == nil)

    -- A window row's Go uses that row's beast, not the last /bs find.
    local realMap, realPoint = C_Map, UiMapPoint
    C_Map, UiMapPoint = mapFake, pointFake
    ns.WaypointTo({ name = "Row Beast", spot = { "Elwynn Forest", 10, 20 } })
    check("Go: the row's own spot", waypoint and waypoint.mapID == 1429 and math.abs(waypoint.y - 0.2) < 0.0001)

    -- Clear, then a new waypoint at once: still one arrival watch.
    SlashCmdList.BEASTSCOUT("way clear")
    runTimers()
    SlashCmdList.BEASTSCOUT("way 80 80")
    SlashCmdList.BEASTSCOUT("way clear")
    SlashCmdList.BEASTSCOUT("way 81 81")
    check("one arrival watch after clear and re-place", #timers == 1, #timers)
    SlashCmdList.BEASTSCOUT("way clear")
    runTimers()
    C_Map, UiMapPoint = realMap, realPoint
end

-- Sharing trust and size -------------------------------------------------------------
do
    local realTime = time
    local clock = 500000
    time = function() return clock end
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}

    -- The reviewer's case: five players' Beast Lore, then one forged tame.
    for i = 1, 5 do ns.ReceiveRecord("Honest" .. i, "R1;990301;Rock Cat;Cat;9;10;l;;Claw4;") end
    check("forged tame accepted as a report", ns.ReceiveRecord("Forger", "R1;990301;Rock Cat;Cat;1;80;t;;Faster Attack5;"))
    local g = BeastScoutDB.guild[990301]
    check("forged tame doesn't outvote five Beast Lores", g.teaches[1][1] == "Claw" and g.teaches[1][2] == 4)
    check("forged 1-80 doesn't stretch the levels", g.levelMin == 9 and g.levelMax == 10, (g.levelMin or "?") .. "-" .. (g.levelMax or "?"))
    -- One report alone, honest levels kept; a lone 1-80 is no level at all.
    ns.ReceiveRecord("Solo", "R1;990302;Lone Cat;Cat;7;8;t;;Bite1;")
    check("a single report keeps its levels", BeastScoutDB.guild[990302].levelMin == 7 and BeastScoutDB.guild[990302].levelMax == 8)

    -- One limit per player, first-hand and passed on together.
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    for i = 1, 600 do ns.ReceiveRecord("Spam", "R1;" .. (3000000 + i) .. ";Junk;Cat;1;1;t;;Bite1;") end
    check("passed-on reports share the player's limit",
        ns.ReceiveRecord("Spam", "P1;3001000;Junk;Cat;1;1;t;;Bite1;") == false)

    -- At most MAX_BEASTS beasts: a new one pushes out the least recently heard.
    for s = 1, 3 do
        for i = 1, 500 do
            clock = clock + 1
            ns.ReceiveRecord("Filler" .. s, "R1;" .. (3100000 + s * 1000 + i) .. ";Junk;Cat;1;1;t;;Bite1;")
        end
    end
    local function count() local n = 0 for _ in pairs(BeastScoutDB.guildReports) do n = n + 1 end return n end
    check("shared beasts capped at 2000", count() == 2000, count())
    clock = clock + 1
    ns.ReceiveRecord("Late", "R1;3200001;New Cat;Cat;1;1;t;;Bite1;")
    check("full: a new beast still gets in", BeastScoutDB.guildReports[3200001] ~= nil and count() == 2000, count())
    check("full: the least recently heard went", BeastScoutDB.guildReports[3000001] == nil
        and BeastScoutDB.guild[3000001] == nil)
    check("full: passed-on data doesn't push anything out",
        ns.ReceiveRecord("Late", "P1;3200002;New Cat;Cat;1;1;t;;Bite1;") == false)

    -- Reports nobody has sent for a year are dropped at startup.
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    ns.ReceiveRecord("Old", "R1;990303;Old Cat;Cat;5;5;t;;Bite1;")
    ns.ReceiveRecord("Fresh", "R1;990304;Fresh Cat;Cat;5;5;t;;Bite1;")
    BeastScoutDB.guildReports[990303].Old.time = clock - 366 * 86400
    ns.StartSharing({ RegisterEvent = function() end })
    check("year-old report dropped", BeastScoutDB.guildReports[990303] == nil and BeastScoutDB.guild[990303] == nil)
    check("recent report kept", BeastScoutDB.guild[990304] ~= nil)
    time = realTime
end

-- Coverage: how many beasts are BeastScout's own vs Handbook only.
do
    local realC, realH = ns.COMMUNITY, ns.HANDBOOK
    ns.COMMUNITY = {
        [1] = { name = "A", family = "Cat", speed = 1.5 },                       -- confirms a Handbook beast
        [2] = { name = "B", family = "Cat", teaches = { { "Bite", 1 } } },      -- not in the Handbook
        [3] = { name = "C", family = "Cat", spots = { { "Elwynn Forest", 1, 1 } } }, -- spots only: not counted
    }
    ns.HANDBOOK = {
        [1] = { name = "A", family = "Cat", speed = 1.5 },
        [4] = { name = "D", family = "Cat", teaches = { { "Claw", 1 } } },
        [5] = { name = "E", family = "Cat" },                                    -- nothing known: not counted
    }
    local c = ns.Coverage()
    check("coverage: ours, new to the Handbook, Handbook only", c.ours == 2 and c.new == 1 and c.handbookOnly == 1 and c.spotsOnly == 1,
        c.ours .. "/" .. c.new .. "/" .. c.handbookOnly)
    SlashCmdList.BEASTSCOUT("help")
    local line
    for _, p in ipairs(printed) do if p:find("Hunters like you", 1, true) then line = p end end
    check("help shows the coverage", line and line:find("Hunters like you have now shared skills and speeds for 2 beasts (1 the Handbook never had), plus spawn points for 1 more. Every tame", 1, true), line)
    check("coverage text leaves out zeros", ns.CoverageText({ ours = 6, new = 0, spotsOnly = 0 })
        == "Hunters like you have now shared skills and speeds for 6 beasts", ns.CoverageText({ ours = 6, new = 0, spotsOnly = 0 }))
    ns.COMMUNITY, ns.HANDBOOK = realC, realH
end

-- Shared pet stats: readings travel as S1 messages and feed find tank.
do
    local saveStats, saveOwn, saveGuild = ns.PET_STATS, BeastScoutDB.petStats, BeastScoutDB.guildStats
    BeastScoutDB.petStats, BeastScoutDB.guildStats = {}, {}

    local msg = ns.EncodeStat("Bear", 24, { health = 1081, armor = 1416, loyalty = 3 })
    check("stat encoded", msg == "S1;Bear;24;1081;1416;3;;", msg)
    local withHunter = ns.EncodeStat("Bear", 24, { health = 1081, armor = 1416, loyalty = 3, hunterStamina = 210, hunterArmor = 1500 })
    check("stat encoded with the hunter's stamina and armor", withHunter == "S1;Bear;24;1081;1416;3;210;1500", withHunter)
    local _, _, hr = ns.DecodeStat(withHunter)
    check("hunter's stats decoded", hr.hunterStamina == 210 and hr.hunterArmor == 1500)
    check("0.13.11's shorter reading still decoded", ns.DecodeStat("S1;Bear;24;1081;1416;3") ~= nil
        and select(3, ns.DecodeStat("S1;Bear;24;1081;1416;3")).hunterStamina == nil)
    local family, level, r = ns.DecodeStat(msg)
    check("stat decoded", family == "Bear" and level == 24 and r.health == 1081 and r.armor == 1416 and r.loyalty == 3)
    check("stat: unknown family rejected", ns.DecodeStat("S1;Dragon;24;1081;1416;3") == nil)
    check("stat: level 0 rejected", ns.DecodeStat("S1;Bear;0;1081;1416;3") == nil)
    check("stat: silly health rejected", ns.DecodeStat("S1;Bear;24;1e999;1416;3") == nil
        and ns.DecodeStat("S1;Bear;24;12.5;1416;3") == nil)
    check("stat: no armor is fine", select(3, ns.DecodeStat("S1;Bear;24;1081;;")).armor == nil)

    ns.OnAddonMessage("BeastScout", msg, "GUILD", "Arwen-Realm")
    check("stat stored per player", BeastScoutDB.guildStats.Bear[24].Arwen.health == 1081)
    check("stat doesn't become a beast", not (BeastScoutDB.guildReports or {})[24])
    for i = 1, 12 do ns.ReceiveStat("Hunter" .. i, "S1;Bear;24;" .. (1000 + i) .. ";1400;") end
    local count = 0
    for _ in pairs(BeastScoutDB.guildStats.Bear[24]) do count = count + 1 end
    check("stat: 10 players kept per family and level", count == 10, count)

    -- A new lowest reading is shared, with the pet's loyalty.
    local queuedStat
    local realQueue = ns.QueueStatShare
    ns.QueueStatShare = function(f, l) queuedStat = f .. l end
    local realLoyalty = ns.PetLoyalty
    ns.PetLoyalty = function() return "Submissive", 3 end
    units.pet = { name = "Roxie", family = "Bear", level = 20, guid = "Pet-0-1-2-3-165189-ROXI" }
    UnitHealthMax = function() return 823 end
    UnitArmor = function(unit) if unit == "player" then return 1400, 1500 end return 1219 end
    UnitStat = function(unit, i) if unit == "player" and i == 3 then return 150, 210, 60, 0 end end
    ns.MeasurePet()
    check("new reading shared", queuedStat == "Bear20", queuedStat)
    check("loyalty kept with the reading", BeastScoutDB.petStats.Bear[20].loyalty == 3)
    check("hunter's stamina and total armor kept with it", BeastScoutDB.petStats.Bear[20].hunterStamina == 210
        and BeastScoutDB.petStats.Bear[20].hunterArmor == 1500)
    queuedStat = nil
    ns.MeasurePet()
    check("the same reading isn't shared again", queuedStat == nil)
    ns.QueueStatShare, ns.PetLoyalty = realQueue, realLoyalty
    UnitHealthMax, UnitArmor, UnitStat, units.pet = nil, nil, nil, nil

    -- Sending your readings, in a full share too.
    local sent = {}
    C_ChatInfo = { SendAddonMessage = function(_, m, channel) sent[#sent + 1] = m end }
    IsInGuild = function() return true end
    ns.QueueStatShare("Bear", 20)
    runTimers()
    check("reading sent", sent[1] == "S1;Bear;20;823;1219;3;210;1500", sent[1])
    sent = {}
    BeastScoutDB.sharedAt = nil
    ns.ShareAll()
    runTimers()
    local hasStat = false
    for _, m in ipairs(sent) do hasStat = hasStat or m == "S1;Bear;20;823;1219;3;210;1500" end
    check("full share sends readings", hasStat)
    C_ChatInfo, IsInGuild, BeastScoutDB.sharedAt = nil, nil, nil

    -- Working out the bonuses: families measured at the same levels, from
    -- Classic's numbers, plus Fox, which Classic doesn't have.
    BeastScoutDB.petStats, BeastScoutDB.guildStats = {}, {}
    local shippedInherit = ns.PET_INHERIT
    ns.PET_INHERIT = {} -- these synthetic pets inherit nothing
    local truth = { Bear = { 1.08, 1.05 }, Wolf = { 1.00, 1.05 }, Cat = { 0.98, 1.00 }, Fox = { 1.10, 1.02 } }
    ns.PET_STATS = {}
    for fam, m in pairs(truth) do
        for _, lvl in ipairs({ 10, 20, 30 }) do
            ns.PET_STATS[#ns.PET_STATS + 1] = { fam, lvl, (100 + 40 * lvl) * m[1], (50 * lvl) * m[2] }
        end
    end
    ns.PET_STATS[#ns.PET_STATS + 1] = { "Bear", 20, 900 * 1.08, 500 } -- a debuffed reading
    local mods = ns.MeasuredFamilyMods()
    local function near(a, b) return a and math.abs(a - b) < 0.005 end
    check("measured: Bear", near(mods.Bear and mods.Bear.health, 1.08) and near(mods.Bear.armor, 1.05),
        mods.Bear and (mods.Bear.health .. " " .. mods.Bear.armor))
    check("measured: Fox, new in Forever", near(mods.Fox and mods.Fox.health, 1.10) and near(mods.Fox.armor, 1.02),
        mods.Fox and (mods.Fox.health .. " " .. mods.Fox.armor))
    check("measured: every pet counted", mods.Bear.pets == 4, mods.Bear.pets)
    units.player = { level = 30 }
    local mark = #printed
    SlashCmdList.BEASTSCOUT("find tank")
    local found = table.concat(printed, "\n", mark + 1)
    check("tank: measured bonuses stay off by default", ns.SHOW_MEASURED_BONUSES == false
        and found:find("Classic numbers, not yet confirmed", 1, true) and not found:find("measured,", 1, true), found)
    ns.SHOW_MEASURED_BONUSES = true
    mark = #printed
    SlashCmdList.BEASTSCOUT("find tank")
    found = table.concat(printed, "\n", mark + 1)
    ns.SHOW_MEASURED_BONUSES = false
    check("tank: says it's measured", found:find("measured in Forever where shown", 1, true), found)
    check("tank: Fox ranked with its measured bonus", found:find("Fox (+10% health, +2% armor; measured, 3 pets)", 1, true), found)
    check("tank: unmeasured families keep Classic's", found:find("Boar (+4% health, +9% armor, Charge)", 1, true), found)
    check("tank: lists what isn't measured yet", found:find("Not measured yet: Bird of Prey, Core Hound.", 1, true), found)

    -- Pets that inherit from their hunters: with the share known, it comes out.
    ns.PET_STATS = {}
    local gear = { 120, 260, 180 }
    for fam, m in pairs(truth) do
        for i, lvl in ipairs({ 10, 20, 30 }) do
            local stam, harm = gear[i] + lvl, 400 + 30 * lvl + (fam == "Cat" and 600 or 0)
            ns.PET_STATS[#ns.PET_STATS + 1] = { fam, lvl, (100 + 40 * lvl) * m[1] + 3 * stam,
                (50 * lvl) * m[2] + 0.35 * harm, stam, harm }
        end
    end
    local raw = ns.MeasuredFamilyMods()
    check("inherited: without the share, Cat's armor comes out wrong", not near(raw.Cat and raw.Cat.armor, 1.00))
    ns.PET_INHERIT = { health = 3, armor = 0.35 }
    local fixed = ns.MeasuredFamilyMods()
    ns.PET_INHERIT = {}
    check("inherited: with it, the bonuses come back", near(fixed.Cat and fixed.Cat.armor, 1.00)
        and near(fixed.Bear.health, 1.08) and near(fixed.Fox.health, 1.10),
        fixed.Cat and (fixed.Cat.armor .. " " .. fixed.Bear.health))
    ns.PET_INHERIT = { health = 3 }
    ns.PET_STATS = { { "Bear", 20, 900, 1000 }, { "Wolf", 20, 850, 950 }, { "Cat", 20, 800, 900 } }
    check("inherited: readings without the hunter's numbers are left out", next(ns.MeasuredFamilyMods()) == nil)
    ns.PET_INHERIT = shippedInherit

    ns.PET_STATS = { { "Bear", 20, 900, 1000 }, { "Bear", 21, 950, 1050 }, { "Bear", 22, 1000, 1100 } }
    check("one family alone: nothing measured", next(ns.MeasuredFamilyMods()) == nil)
    ns.PET_STATS = {}
    check("no readings: nothing measured", next(ns.MeasuredFamilyMods()) == nil)

    BeastScoutDB.guildStats = { Bear = { [20] = { Arwen = { health = 1 } } } }
    ns.ForgetGuildData()
    check("forget shared forgets readings", next(BeastScoutDB.guildStats) == nil)
    ns.PET_STATS, BeastScoutDB.petStats, BeastScoutDB.guildStats = saveStats, saveOwn, saveGuild
end

-- A fresh tame's passive read a rank low, corrected when the pet is read again.
do
    local saveNpcs, saveLinks, savePets = BeastScoutDB.npcs, BeastScoutDB.tamedPets, BeastScoutDB.pets
    BeastScoutDB.npcs, BeastScoutDB.tamedPets, BeastScoutDB.pets = {}, {}, {}
    local shared = {}
    local realQueue = ns.QueueShare
    ns.QueueShare = function(id) shared[#shared + 1] = id end
    BeastScoutDB.npcs[259388] = { name = "Mystmane", family = "Bear", teachesSource = "tame", speedSource = "tame",
        speed = 1.7, teaches = { { "Faster Attack", 1 }, { "Swipe", 1 } } }
    BeastScoutDB.npcs[2163] = { name = "Thistle Bear", family = "Bear", teachesSource = "tame", speedSource = "tame",
        speed = 2.0, teaches = { { "Claw", 2 } } }
    ns.LinkTame(259388, "Pet-0-1-2-3-165189-AAAA", "Bear", "Bear")

    units.pet = { name = "Bear", family = "Bear", level = 13, guid = "Pet-0-1-2-3-165189-AAAA" }
    petSpells = { { "Faster Attack I", "" }, { "Swipe", "Rank 1" } }
    ns.RememberPet()
    check("tame link: same reading changes nothing", BeastScoutDB.npcs[259388].teaches[1][2] == 1 and #shared == 0)

    -- Renamed while out (same GUID), then the game shows the real rank.
    units.pet.name = "River"
    petSpells = { { "Faster Attack II", "" }, { "Swipe", "Rank 1" } }
    local mark = #printed
    ns.RememberPet()
    local r = BeastScoutDB.npcs[259388]
    check("tame link: passive corrected", r.teaches[1][1] == "Faster Attack" and r.teaches[1][2] == 2
        and r.teaches[2][1] == "Swipe" and r.speed == 1.6, r.teaches[1][2] .. " " .. tostring(r.speed))
    check("tame link: correction shared and said", shared[1] == 259388
        and printed[mark + 1]:find("Faster Attack 2, attack speed 1.6 (it showed Faster Attack 1 at first)", 1, true),
        printed[mark + 1])
    check("tame link: follows the rename", BeastScoutDB.tamedPets[259388].key == "River|Bear")

    -- Summoned again with a new GUID: found by name.
    units.pet.guid = "Pet-0-1-2-3-165189-BBBB"
    petSpells = { { "Faster Attack III", "" }, { "Swipe", "Rank 1" } }
    ns.RememberPet()
    check("tame link: found by name after a new GUID", BeastScoutDB.npcs[259388].teaches[1][2] == 3
        and BeastScoutDB.tamedPets[259388].guid == "Pet-0-1-2-3-165189-BBBB")

    -- A later tame with the same default name takes the name over.
    ns.LinkTame(2163, "Pet-0-1-2-3-165189-CCCC", "River", "Bear")
    units.pet = { name = "River", family = "Bear", level = 12, guid = "Pet-0-1-2-3-165189-DDDD" }
    petSpells = { { "Claw", "Rank 2" }, { "Slower Attack II", "" } }
    ns.RememberPet()
    check("tame link: a name points only at the newest tame", BeastScoutDB.npcs[259388].teaches[1][2] == 3
        and BeastScoutDB.npcs[2163].speed == 2.5)

    -- No passive showing: nothing taken away. Old links expire.
    petSpells = { { "Claw", "Rank 2" } }
    ns.RememberPet()
    check("tame link: a missing passive isn't a correction", BeastScoutDB.npcs[2163].speed == 2.5)
    BeastScoutDB.tamedPets[2163].at = -1e9
    ns.RememberPet()
    check("tame link: expires after two weeks", BeastScoutDB.tamedPets[2163] == nil)

    -- The real rank showing up with no fight or summon: a spellbook update,
    -- a reload or /beastscout pet still corrects it (Juvenile Snow Leopard).
    BeastScoutDB.npcs[1199] = { name = "Juvenile Snow Leopard", family = "Cat", teachesSource = "tame",
        speedSource = "tame", speed = 1.6, teaches = { { "Cower", 1 }, { "Faster Attack", 2 } } }
    ns.LinkTame(1199, "Pet-0-1-2-3-165189-EEEE", "Cat", "Cat")
    units.pet = { name = "Cat", family = "Cat", level = 5, guid = "Pet-0-1-2-3-165189-EEEE" }
    petSpells = { { "Cower", "Rank 1" }, { "Faster Attack III", "" } }
    runTimers()
    ns.OnCollectEvent("PET_BAR_UPDATE")
    ns.OnCollectEvent("SPELLS_CHANGED")
    check("spellbook update: one read queued for a burst of events", #timers == 1, #timers)
    runTimers()
    check("spellbook update: fresh tame corrected", BeastScoutDB.npcs[1199].speed == 1.5)
    BeastScoutDB.npcs[1199].teaches, BeastScoutDB.npcs[1199].speed = { { "Cower", 1 }, { "Faster Attack", 2 } }, 1.6
    SlashCmdList.BEASTSCOUT("pet")
    check("/beastscout pet: fresh tame corrected", BeastScoutDB.npcs[1199].speed == 1.5)

    -- A new cat also called "Cat" (a Feral Mountain Lion, Faster Attack 6):
    -- it isn't the Snow Leopard, so the Snow Leopard keeps Faster Attack 3.
    units.pet = { name = "Cat", family = "Cat", level = 28, guid = "Pet-0-1-2-3-165189-FFFF" }
    petSpells = { { "Cower", "Rank 3" }, { "Faster Attack VI", "" } }
    ns.RememberPet()
    check("tame link: a different pet with the same name isn't a correction",
        BeastScoutDB.npcs[1199].teaches[2][2] == 3 and BeastScoutDB.npcs[1199].speed == 1.5,
        BeastScoutDB.npcs[1199].teaches[2][2])
    -- Even a one-rank change waits while a tame is being recorded.
    petSpells = { { "Cower", "Rank 1" }, { "Faster Attack IV", "" } }
    units.target = { name = "Feral Mountain Lion", family = "Cat", level = 28, guid = "Creature-0-1-2-3-2385-0000ABCD" }
    ns.OnCollectEvent("UNIT_SPELLCAST_SENT", "player", "Feral Mountain Lion", "cast-1", 1515)
    ns.RememberPet()
    check("tame link: no corrections while a tame is being recorded", BeastScoutDB.npcs[1199].teaches[2][2] == 3)
    ns.OnCollectEvent("UNIT_SPELLCAST_INTERRUPTED", "player", "cast-1", 1515)
    units.target = nil

    ns.QueueShare, units.pet, petSpells = realQueue, nil, {}
    BeastScoutDB.npcs, BeastScoutDB.tamedPets, BeastScoutDB.pets = saveNpcs, saveLinks, savePets
end

-- Your current pets: renames and the stable -------------------------------------------
do
    local savePets, saveIgnore, saveTrainer, saveLinks = BeastScoutDB.pets, BeastScoutDB.ignore, ns.Trainer(), BeastScoutDB.tamedPets
    local savePet, saveSpells = units.pet, petSpells
    BeastScoutDB.pets, BeastScoutDB.tamedPets = {}, {}
    units.pet = { name = "Cat", family = "Cat", level = 20, guid = "Pet-0-1-2-3-4-CAT" }
    petSpells = { { "Claw", "Rank 3" } }
    ns.RememberPet()
    BeastScoutDB.ignore = { ["Cat|Cat"] = { Cower = true } }
    SetTrainer({ skills = {}, pet = "Cat|Cat" })

    -- The game's rename prompt, then the new name shows on the pet.
    ns.OnPetRename("Gatineo")
    runTimers()
    units.pet.name = "Gatineo"
    ns.RememberPet()
    check("rename: the old name is gone", BeastScoutDB.pets["Cat|Cat"] == nil)
    check("rename: the pet is kept under its new name", BeastScoutDB.pets["Gatineo|Cat"] ~= nil
        and BeastScoutDB.pets["Gatineo|Cat"].known.Claw == 3)
    check("rename: hidden skills follow the pet", BeastScoutDB.ignore["Gatineo|Cat"] and BeastScoutDB.ignore["Gatineo|Cat"].Cower
        and BeastScoutDB.ignore["Cat|Cat"] == nil)
    check("rename: the Beast Training reading follows the pet", ns.Trainer().pet == "Gatineo|Cat")

    -- A pet called the same but of another family isn't the renamed one.
    BeastScoutDB.pets["Wolf|Wolf"] = { name = "Wolf", family = "Wolf", known = {}, seen = 1 }
    ns.OnPetRename("Gatineo")
    units.pet.family = "Wolf"
    ns.RememberPet()
    units.pet.family = "Cat"
    check("rename: another family's record isn't moved", BeastScoutDB.pets["Gatineo|Cat"] ~= nil)

    -- The stable: the game numbers each pet; records follow the number and
    -- their owner, and pets not in the stable any more are forgotten.
    local realStable, realRealm, savePlayerName = C_StableInfo, GetRealmName, units.player.name
    units.player.name, GetRealmName = "Hunta", function() return "Forever" end
    local ME, OTHER = "Hunta Stormfang", "Alt Brightwing"
    check("owner: the character's first and last name, no realm", ns.CharKey() == ME, ns.CharKey())
    local P = BeastScoutDB.pets
    local function Count() local n = 0 for _ in pairs(BeastScoutDB.pets) do n = n + 1 end return n end
    local slots = {}
    C_StableInfo = { GetStablePetInfo = function(slot) return slots[slot] end }
    BeastScoutDB.pets = {
        ["Gatineo|Cat"] = { name = "Gatineo", family = "Cat", known = { Claw = 3 } },
        ["Fang|Wolf"] = { name = "Fang", family = "Wolf", known = {} },
        ["Bear|Bear"] = { name = "Bear", family = "Bear", known = {} }, -- no owner yet: kept until seen
        ["#3|" .. ME] = { name = "Boar", family = "Boar", known = {}, petNumber = 3, owner = ME },
        ["#3|" .. OTHER] = { name = "Owl", family = "Owl", known = {}, petNumber = 3, owner = OTHER },
    }
    BeastScoutDB.ignore = { ["Fang|Wolf"] = { Growl = true } }
    units.pet = { name = "Gatineo", family = "Cat", level = 20, guid = "Pet-0-1-2-3-4-CAT" }
    slots = { { name = "Gatineo", familyName = "Cat", petNumber = 7, level = 20 },
        nil, { name = "Fang", familyName = "Lobo", petNumber = 9, level = 18 } } -- an empty slot between; a family word not known yet
    local gone = ns.SyncStable(true)
    P = BeastScoutDB.pets
    check("stable: old records move to their pet's number", P["#7|" .. ME] and P["#7|" .. ME].known.Claw == 3
        and P["#9|" .. ME] and P["Gatineo|Cat"] == nil and P["Fang|Wolf"] == nil)
    check("stable: hidden skills follow the record", BeastScoutDB.ignore["#9|" .. ME] and BeastScoutDB.ignore["#9|" .. ME].Growl)
    check("stable: your pets that aren't in it are forgotten", P["#3|" .. ME] == nil, table.concat(gone or {}, ","))
    check("stable: another hunter's pets on the account stay", P["#3|" .. OTHER] ~= nil)
    check("stable: a record with no owner waits until its pet is seen", P["Bear|Bear"] ~= nil)
    ns.RememberPet()
    check("stable: the pet out is read under its number", P["#7|" .. ME] and P["#7|" .. ME].owner == ME and Count() == 4)

    -- A rename anywhere: the record keeps its number and takes the new name.
    slots[3] = { name = "Presa", familyName = "Wolf", petNumber = 9, level = 18 }
    ns.SyncStable(true)
    check("stable: a renamed pet keeps its record", P["#9|" .. ME].name == "Presa" and BeastScoutDB.ignore["#9|" .. ME].Growl)

    -- A new pet with an old pet's name: let go of Gatineo (7), tame another Gatineo (8).
    slots = { { name = "Gatineo", familyName = "Cat", petNumber = 8, level = 10 }, { name = "Presa", familyName = "Wolf", petNumber = 9, level = 18 } }
    units.pet.level = 10
    petSpells = { { "Bite", "Rank 1" } }
    ns.RememberPet()
    check("stable: a new pet with an old name gets its own record", P["#8|" .. ME] and P["#8|" .. ME].known.Bite == 1
        and P["#7|" .. ME].known.Claw == 3)
    ns.SyncStable(true)
    check("stable: then only the pet you let go is forgotten", P["#7|" .. ME] == nil and P["#8|" .. ME] ~= nil)

    -- Two pets with the same name and family stay apart, and renaming one moves nothing.
    slots[3] = { name = "Gatineo", familyName = "Cat", petNumber = 11, level = 30 }
    P["#11|" .. ME] = { name = "Gatineo", family = "Cat", known = { Claw = 6 }, petNumber = 11, owner = ME }
    slots[3] = { name = "Tom", familyName = "Cat", petNumber = 11, level = 30 }
    ns.SyncStable(true)
    check("stable: same name and family: two records, the rename keeps its skills", P["#11|" .. ME].name == "Tom"
        and P["#11|" .. ME].known.Claw == 6 and P["#8|" .. ME].known.Claw == nil)

    -- Same name, other family: both stay.
    P["#12|" .. ME] = { name = "Rex", family = "Bear", known = {}, petNumber = 12, owner = ME }
    P["#13|" .. ME] = { name = "Rex", family = "Boar", known = {}, petNumber = 13, owner = ME }
    slots[4] = { name = "Rex", familyName = "Bear", petNumber = 12 }
    slots[5] = { name = "Rex", familyName = "Boar", petNumber = 13 }
    ns.SyncStable(true)
    check("stable: same name, other family: both pets stay", P["#12|" .. ME] and P["#13|" .. ME])

    -- A list still loading holds only the pet that's out: nothing is forgotten
    -- away from the stable, nor when two readings disagree.
    local before = Count()
    local full = slots
    slots = { full[1] }
    ns.SyncStable(true)
    check("stable: a list with only the pet that's out forgets nothing away from the stable", Count() == before)
    ns.SyncStable()
    slots = { full[1], full[2] }
    runTimers()
    check("stable: two readings that disagree forget nothing", Count() == before)
    ns.SyncStable()
    runTimers()
    check("stable: two readings that agree forget the pets you no longer have", P["#11|" .. ME] == nil
        and P["#12|" .. ME] == nil and P["#9|" .. ME] ~= nil and P["#3|" .. OTHER] ~= nil)
    -- At the stable a single pet counts: you may really have only one.
    ns.OnStableWindow(true)
    slots = { full[1] }
    ns.SyncStable(true)
    ns.OnStableWindow(false)
    check("stable: at the stable, a single pet's list counts", P["#9|" .. ME] == nil and P["#8|" .. ME] ~= nil)

    -- Logging in on another hunter: the first one's pets stay.
    units.player.name, playerFullName = "Alt", { "Alt", "Brightwing" }
    local mine = Count()
    slots = { { name = "Owl", familyName = "Owl", petNumber = 3 }, { name = "Hawk", familyName = "Owl", petNumber = 4 } }
    units.pet = nil
    ns.SyncStable(true)
    check("stable: another hunter's stable forgets none of the first one's pets", Count() == mine and P["#8|" .. ME] ~= nil)
    check("stable: My pets lists only this character's", ns.PetIsMine(P["#3|" .. OTHER]) and not ns.PetIsMine(P["#8|" .. ME])
        and ns.PetIsMine(P["Bear|Bear"]))
    units.player.name, playerFullName = "Hunta", { "Hunta", "Stormfang" }

    -- The realm name changes (empty, or "CAMWOW US1 Realm 3 PvE"): the owner doesn't.
    GetRealmName = function() return "" end
    check("owner: an empty realm changes nothing", ns.CharKey() == ME)
    GetRealmName = function() return "CAMWOW US1 Realm 3 PvE" end
    check("owner: another realm name changes nothing", ns.CharKey() == ME)
    playerFullName = { "Hunta Stormfang", "CAMWOW US1 Realm 3 PvE" }
    check("owner: a full name in one piece", ns.CharKey() == ME)
    -- The last name shows a moment after login: no owner until it does.
    playerFullName = { "Hunta", nil }
    GetUnitName = nil
    check("owner: waits for the last name", ns.CharKey() == nil)
    local count0 = Count()
    units.pet = { name = "Gatineo", family = "Cat", level = 10, guid = "Pet-0-1-2-3-4-CAT" }
    ns.RememberPet()
    ns.SyncStable(true)
    check("owner: nothing saved or forgotten under a partial name", Count() == count0)
    runTimers()
    now = now + 21
    check("owner: a character with no last name is taken by its name in time", ns.CharKey() == "Hunta")
    now = now - 21
    playerFullName = { "Hunta", "Stormfang" }
    -- Owners saved as "Name - Realm" by the first version of this branch move over.
    P["#20|Hunta - Forever"] = { name = "Old", family = "Cat", known = {}, petNumber = 20, owner = "Hunta - Forever" }
    ns.SyncStable(true)
    check("owner: old \"Name - Realm\" owners become the full name", P["#20|Hunta - Forever"] == nil or P["#20|Hunta - Forever"].owner == ME)

    -- A stable that lags after a level-up: slot 1 still has the old level.
    for k in pairs(P) do P[k] = nil end
    P["#8|" .. ME] = { name = "Gatineo", family = "Cat", level = 10, known = {}, petNumber = 8, owner = ME }
    slots = { { name = "Gatineo", familyName = "Cat", petNumber = 8, level = 10 } }
    units.pet = { name = "Gatineo", family = "Cat", level = 11, guid = "Pet-0-1-2-3-4-CAT" }
    ns.RememberPet()
    check("late stable: the pet's numbered record is reused", P["#8|" .. ME].level == 11 and P["Gatineo|Cat"] == nil and Count() == 1)
    -- A leftover record by name and family goes once the number is known.
    P["Gatineo|Cat"] = { name = "Gatineo", family = "Cat", level = 11, known = {}, owner = ME }
    slots[1].level = 11
    ns.RememberPet()
    check("late stable: a leftover record goes once the number is known", P["Gatineo|Cat"] == nil and Count() == 1)
    P["Gatineo|Cat"] = { name = "Gatineo", family = "Cat", level = 11, known = {}, owner = ME }
    ns.SyncStable(true)
    check("late stable: the stable list clears a leftover too", P["Gatineo|Cat"] == nil and P["#8|" .. ME] ~= nil)

    C_StableInfo = { GetStablePetInfo = function() return nil end }
    before = Count()
    check("stable: no list from the game forgets nothing", ns.SyncStable(true) == nil and Count() == before)
    C_StableInfo, GetRealmName, units.player.name = realStable, realRealm, savePlayerName

    BeastScoutDB.pets, BeastScoutDB.ignore, BeastScoutDB.tamedPets = savePets, saveIgnore, saveLinks
    SetTrainer(saveTrainer)
    units.pet, petSpells = savePet, saveSpells
end

-- Each hunter keeps their own Beast Training list --------------------------------
do
    local saveTrainer, saveName, saveFull = ns.Trainer(), units.player.name, playerFullName
    local saveApi = { GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceLevelReq, GetTrainerServiceCost }
    local window = { { "Bite", "used", 8, "Rank 2" }, { "Claw", "available", 8, "Rank 2" } }
    GetNumTrainerServices = function() return #window end
    GetTrainerServiceInfo = function(i) local w = window[i] return w[1], w[2], "Interface\\Icons\\x", w[3], w[4] end
    GetTrainerServiceLevelReq, GetTrainerServiceCost = nil, nil
    local old = { skills = { Dash = { { state = "used", level = 30 } } } }
    SetTrainer(old)
    units.player.name, playerFullName = "Hunta", { "Hunta", "Stormfang" }
    check("training list: the old shared one stands in", ns.Trainer() == old)
    ns.ReadBeastTraining()
    local first = ns.Trainer()
    check("training list: a new reading replaces the shared one", first ~= old and first.skills.Bite
        and BeastScoutDB.trainer == nil and BeastScoutDB.trainers["Hunta Stormfang"] == first)
    units.player.name, playerFullName = "Alt", { "Alt", "Brightwing" }
    check("training list: a second hunter starts without one", ns.Trainer() == nil and ns.TrainerRank("Bite") == 0)
    window = { { "Claw", "used", 8, "Rank 2" } }
    ns.ReadBeastTraining()
    check("training list: the second hunter's own skills", ns.TrainerRank("Bite") == 0 and ns.TrainerRank("Claw") == 2)
    units.player.name, playerFullName = "Hunta", { "Hunta", "Stormfang" }
    check("training list: the first hunter's is untouched", ns.Trainer() == first and ns.TrainerRank("Bite") == 2)
    -- Read before the last name is known: used at once, filed when it is.
    local key = ns.CharKey
    SetTrainer(nil)
    window = { { "Bite", "used", 8, "Rank 2" } }
    ns.CharKey = function() return nil end
    ns.ReadBeastTraining()
    local early = ns.Trainer()
    check("training list: readable before the full name is known", early and early.skills.Bite ~= nil)
    ns.CharKey = key
    check("training list: filed once the name is known", ns.Trainer() == early and BeastScoutDB.trainer == nil
        and BeastScoutDB.trainers["Hunta Stormfang"] == early)
    units.player.name, playerFullName = saveName, saveFull
    GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceLevelReq, GetTrainerServiceCost = table.unpack(saveApi, 1, 4)
    SetTrainer(saveTrainer)
end

-- A rank below one Beast Training already offers isn't worth a tame -----------------------
do
    local savePet, saveSpells, saveTrainer, saveIgnore = units.pet, petSpells, ns.Trainer(), BeastScoutDB.ignore
    BeastScoutDB.ignore = nil
    units.pet = { name = "Buffy", family = "Cat", level = 28, guid = "Pet-0-1-2-3-4-BUF" }
    petSpells = { { "Cower", "Rank 3" } }
    -- Bite 2 to 4 learned, never Bite 1.
    SetTrainer({ skills = { Bite = { [2] = { state = "used", level = 8 }, [3] = { state = "used", level = 16 },
        [4] = { state = "used", level = 24 } } } })
    check("covered: no tame for Bite 1 when Bite 4 can be trained", #ns.UpgradesFor({ { "Bite", 1 } }) == 0)
    check("covered: a rank above the training list is still an upgrade", #ns.UpgradesFor({ { "Bite", 5 } }) == 1)
    check("covered: a skill not in the training list is still an upgrade", #ns.UpgradesFor({ { "Claw", 1 } }) == 1)
    local o = ns.UpgradeOptions({ { "Bite", 1 } })[1]
    check("covered: Bite 1 itself still isn't called trainable", o and o.covered and not o.trainable)
    units.pet.level = 5
    check("covered: a pet too young for the better ranks can still use Bite 1", #ns.UpgradesFor({ { "Bite", 1 } }) == 1)
    units.pet, petSpells, BeastScoutDB.ignore = savePet, saveSpells, saveIgnore
    SetTrainer(saveTrainer)
end

-- The attack speed of the beast behind a pet you already have.
do
    local saveNpcs, saveLinks, savePets = BeastScoutDB.npcs, BeastScoutDB.tamedPets, BeastScoutDB.pets
    local saveGuild, saveReports, saveStable = BeastScoutDB.guild, BeastScoutDB.guildReports, C_StableInfo
    BeastScoutDB.npcs, BeastScoutDB.tamedPets, BeastScoutDB.pets = {}, {}, {}
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    local shared, slot1 = {}, nil
    local realQueue = ns.QueueShare
    ns.QueueShare = function(id) shared[#shared + 1] = id end
    C_StableInfo = { GetStablePetInfo = function(i) if i == 1 then return slot1 end end }
    local function out(name, family, level, creatureID, spells, guid)
        units.pet = { name = name, family = family, level = level, guid = guid or ("Pet-0-1-2-3-165189-" .. name) }
        slot1 = { name = name, familyName = family, level = level, creatureID = creatureID }
        petSpells = spells
    end
    local function twice() ns.RememberPet() now = now + 5 ns.RememberPet() end
    local npcs = BeastScoutDB.npcs

    out("Buffy", "Cat", 28, 2385, { { "Cower", "Rank 3" }, { "Faster Attack VI", "" } })
    ns.RememberPet()
    check("pet speed: one reading isn't enough", npcs[2385] == nil)
    ns.RememberPet()
    check("pet speed: nor two at once", npcs[2385] == nil)
    now = now + 5
    ns.RememberPet()
    local r = npcs[2385]
    check("pet speed: Buffy's beast", r and r.name == "Feral Mountain Lion" and r.speed == 1.2 and r.speedSource == "pet")
    check("pet speed: skills aren't recorded, nor where you stand", r and not r.teaches and not r.zones and not r.spots)
    check("pet speed: shared once", #shared == 1 and shared[1] == 2385)
    twice()
    check("pet speed: the same again changes nothing", #shared == 1)
    petSpells = { { "Cower", "Rank 3" } }
    twice()
    check("pet speed: a passive not listed yet doesn't undo it", npcs[2385].speed == 1.2)
    ns.FixTameSpeeds()
    units.target = { name = "Feral Mountain Lion", family = "Cat", level = 28, guid = "Creature-0-1-2-3-2385-0000ABCD" }
    ns.Observe("target")
    units.target = nil
    check("pet speed: kept after a reload and a sighting", npcs[2385].speed == 1.2 and npcs[2385].speedSource == "pet")

    out("River", "Bear", 26, 259388, { { "Swipe", "Rank 1" }, { "Faster Attack II", "" } })
    twice()
    check("pet speed: River's beast", npcs[259388] and npcs[259388].name == "Mystmane" and npcs[259388].speed == 1.6)

    npcs[259388] = { name = "Mystmane", family = "Bear", teachesSource = "tame", speedSource = "tame", speed = 1.6,
        teaches = { { "Faster Attack", 2 } } }
    local before = #shared
    twice()
    check("pet speed: your own tame stands", npcs[259388].speedSource == "tame" and #shared == before)

    npcs[259388] = nil
    slot1.name = "Buffy"
    twice()
    check("pet speed: the stable still showing another pet", npcs[259388] == nil)
    out("River", "Cat", 26, 259388, { { "Bite", "Rank 1" } })
    twice()
    check("pet speed: a family that doesn't match", npcs[259388] == nil)
    out("River", "Bear", 26, 9999999, { { "Bite", "Rank 1" } })
    twice()
    check("pet speed: a beast we have no name for", npcs[9999999] == nil)
    out("River", "Bear", 26, 259388, {})
    twice()
    check("pet speed: an empty spellbook says nothing", npcs[259388] == nil)
    slot1 = nil
    petSpells = { { "Bite", "Rank 1" } }
    twice()
    check("pet speed: no stable info", npcs[259388] == nil)
    out("River", "Bear", 26, 259388, { { "Bite", "Rank 1" } })
    twice()
    check("pet speed: no passive is 2.0", npcs[259388] and npcs[259388].speed == 2.0)

    -- A passive this client can't name isn't "no passive".
    npcs[259388] = nil
    local saveTexture = GetSpellTexture
    GetSpellTexture = function() return 132150 end
    out("River", "Bear", 26, 259388, { { "Ataque raro", "" } })
    local _, _, unread = ns.ReadPetAbilities()
    twice()
    check("pet speed: an unreadable passive isn't 2.0", unread and npcs[259388] == nil)
    GetSpellTexture = saveTexture

    -- Sharing.
    ns.QueueShare = realQueue
    local msg = ns.EncodeRecord(2385, npcs[2385])
    local id, rep = ns.DecodeRecord(msg)
    check("pet speed: share round trip", id == 2385 and rep.speed == 1.2 and rep.pet and not rep.teaches, msg)
    check("pet speed: sent with no skills and marked", msg:match("^R1;2385;[^;]+;Cat;28;28;;1%.2;;;2;p$"), msg)
    check("pet speed: made-up speed rejected", ns.DecodeRecord("R1;2385;X;Cat;;;;1.23;;;2;p") == nil)
    local _, both = ns.DecodeRecord(ns.EncodeRecord(2385, { name = "Feral Mountain Lion", family = "Cat", speed = 1.2,
        speedSource = "pet", teaches = { { "Cower", 3 } }, teachesSource = "lore" }))
    check("pet speed: sent along with a Beast Lore", both.source == "lore" and both.speed == 1.2 and both.teaches[1][2] == 3)
    local tame = "R1;2385;Feral Mountain Lion;Cat;27;27;t;1.2;Cower3,Faster Attack6;;2"
    check("tame shares are unchanged", ns.EncodeRecord(2385, { name = "Feral Mountain Lion", family = "Cat", levelMin = 27,
        levelMax = 27, speed = 1.2, speedSource = "tame", teaches = { { "Cower", 3 }, { "Faster Attack", 6 } }, teachesSource = "tame" }) == tame)
    ns.ReceiveRecord("Ann", tame)
    ns.ReceiveRecord("Ann", msg)
    local g = BeastScoutDB.guild[2385]
    check("pet speed: doesn't replace the same player's tame", g.teaches and #g.teaches == 2 and g.speedReports == 1)
    ns.ReceiveRecord("Bob", msg)
    g = BeastScoutDB.guild[2385]
    check("pet speed: another player's counts", g.speedReports == 2 and g.teachesReports == 1, g.speedReports)

    npcs[2385] = nil
    BeastScoutDB.guild, BeastScoutDB.guildReports = {}, {}
    ns.ReceiveRecord("Bob", msg) ns.ReceiveRecord("Cat", msg)
    local passed = ns.PassOnRecord(2385)
    local _, relay = ns.DecodeRecord(ns.EncodeRecord(2385, passed, true))
    check("pet speed: passed on once two agree", relay and relay.passed and relay.speed == 1.2)

    units.pet, petSpells, C_StableInfo = nil, {}, saveStable
    BeastScoutDB.npcs, BeastScoutDB.tamedPets, BeastScoutDB.pets = saveNpcs, saveLinks, savePets
    BeastScoutDB.guild, BeastScoutDB.guildReports = saveGuild, saveReports
end

-- Translations ---------------------------------------------------------------------
do
    -- A label longer than its button widens it; a short one leaves it alone.
    local realFrame, width = CreateFrame, nil
    CreateFrame = function()
        local label
        return setmetatable({ SetText = function(_, t) label = t end, SetWidth = function(_, w) width = w end,
            GetFontString = function() return { GetStringWidth = function() return #label * 7 end } end },
            { __index = function(_, k) if k ~= "text" then return function() end end end })
    end
    ns.Look.Button({}, "My pets", 80)
    check("button: a short label keeps its width", width == 80, width)
    ns.Look.Button({}, "Configuracoes", 80)
    check("button: a long label widens it", width == 13 * 7 + 16, width)
    CreateFrame = realFrame

    -- A title that wraps pushes the rows down, and a full list still fits.
    local function rows(height)
        local at, f = {}, { title = { GetStringHeight = function() return height end }, rows = {} }
        for i = 1, 14 do f.rows[i] = { SetPoint = function(_, _, _, y) at[i] = y end } end
        ns.PlaceRows(f)
        return at
    end
    check("list: a one-line title leaves the rows alone", rows(14)[1] == -138 and rows(14)[14] == -385)
    check("list: a wrapped title pushes them down", rows(30)[1] == -150 and rows(30)[14] >= -385, rows(30)[14])

    -- Every translation keeps its key's placeholders, in the same order.
    local function Placeholders(text)
        local out = {}
        for p in text:gsub("%%%%", ""):gmatch("%%[%-%d%.]*[sdif]") do out[#out + 1] = p end
        return table.concat(out, " ")
    end
    for code, strings in pairs(ns.LOCALES) do
        local bad = {}
        for key, text in pairs(strings) do
            if type(text) ~= "string" or Placeholders(key) ~= Placeholders(text) then bad[#bad + 1] = key end
        end
        check("translations: " .. code .. " keeps every placeholder", #bad == 0, bad[1])
    end

    -- Every ns.T("...") text in the code has a Brazilian Portuguese translation.
    local missing = {}
    for _, file in ipairs({ "Advice.lua", "BeastScout.lua", "Collect.lua", "Data.lua", "Food.lua", "Settings.lua", "Share.lua", "UI.lua" }) do
        local f = assert(io.open(file, "r"))
        local code = f:read("*a")
        f:close()
        for key in code:gmatch('ns%.T%("(.-)"[,)]') do
            key = key:gsub('\\"', '"')
            if not ns.LOCALES.ptBR[key] then missing[#missing + 1] = file .. ": " .. key end
        end
    end
    -- Missing text only warns: new English text must never block a release.
    local function Warn(list, what)
        if #list == 0 then return end
        io.write(("WARNING: %d %s without a ptBR translation (shown in English):\n"):format(#list, what))
        for _, k in ipairs(list) do io.write("  " .. k .. "\n") end
    end
    Warn(missing, "ns.T texts")

    -- Settings labels and other English keys kept in tables.
    local keys = {}
    for _, s in ipairs(ns.SETTINGS) do
        if s.heading then keys[#keys + 1] = s.heading end
        if s.label then keys[#keys + 1] = s.label end
        if s.tip then keys[#keys + 1] = s.tip end
    end
    for _, k in ipairs({ "Fastest", "Tank", "Upgrades for my pet", "This zone", "Wishlist", "Hidden skills",
        "Beasts on your wishlist: their nameplate rings the rare alert.",
        "Skills you've told BeastScout to stop suggesting, with Show to bring each back.",
        "Game language", "tamed",
        "Meat", "Fish", "Bread", "Cheese", "Fruit", "Fungus", "Raw Fish" }) do
        keys[#keys + 1] = k
    end
    local untranslated = {}
    for _, k in ipairs(keys) do
        if not ns.LOCALES.ptBR[k] then untranslated[#untranslated + 1] = k end
    end
    Warn(untranslated, "settings and list labels")

    -- Switching language: English by default, Portuguese when chosen, the
    -- game's language when "auto".
    local saveLang = BeastScoutDB.language
    BeastScoutDB.language = "ptBR"
    ns.ApplyLanguage()
    check("translations: ptBR picked", ns.LANG == "ptBR" and ns.T("Attack speed") ~= "Attack speed")
    check("translations: missing text falls back to English", ns.T("no such text %d", 3) == "no such text 3")
    check("translations: own tooltip lines still recognised", ns.IsOwnLine(ns.T("Attack speed") .. " (x)"))
    BeastScoutDB.language = "enUS"
    ns.ApplyLanguage()
    check("translations: English picked", ns.LANG == "enUS" and ns.T("Attack speed") == "Attack speed")
    local realGetLocale = GetLocale
    GetLocale = function() return "ptBR" end
    BeastScoutDB.language = nil
    ns.ApplyLanguage()
    check("translations: auto follows the game", ns.LANG == "ptBR")
    -- Skill names are the game's own, by spell ID, never our translation.
    local realSpellInfo, realSpell, saveMood = GetSpellInfo, C_Spell, PET_HAPPINESS3
    C_Spell, PET_HAPPINESS3 = nil, "Jogo feliz"
    GetSpellInfo = function(id) return "Jogo" .. id .. " II" end
    check("translations: a skill shows the game's name", ns.AbilityLabel("Bite") == "Jogo17253", ns.AbilityLabel("Bite"))
    check("translations: so do Beast Lore and Beast Training",
        ns.AbilityLabel("Beast Lore") == "Jogo1462" and ns.AbilityLabel("Beast Training") == "Jogo5149")
    check("translations: and the pet's happiness", ns.GameText("PET_HAPPINESS3", "Happy") == "Jogo feliz")
    GetLocale = function() return "enUS" end
    ns.ApplyLanguage()
    check("translations: in English too, skills show the game's name",
        ns.LANG == "enUS" and ns.AbilityLabel("Bite") == "Jogo17253" and ns.GameText("PET_HAPPINESS3", "Happy") == "Jogo feliz")
    GetLocale = function() return "ptBR" end
    BeastScoutDB.language = "enUS"
    ns.ApplyLanguage()
    check("translations: English picked on a Portuguese game keeps English names", ns.AbilityLabel("Bite") == "Bite")
    BeastScoutDB.language = nil
    GetSpellInfo, C_Spell, PET_HAPPINESS3 = realSpellInfo, realSpell, saveMood
    GetLocale = function() return "deDE" end
    ns.ApplyLanguage()
    check("translations: a game language without a translation shows English", ns.LANG == "enUS")
    GetLocale = realGetLocale
    BeastScoutDB.language = saveLang
    ns.ApplyLanguage()
end

-- The zone list's setting: one button steps Chat -> Window -> Off.
do
    local saveMode = BeastScoutDB.zoneList
    ns.SetZoneListMode("chat")
    if not (_G.BeastScoutSettingsFrame and _G.BeastScoutSettingsFrame:IsShown()) then ns.ToggleSettings() end
    local row
    for _, r in ipairs(_G.BeastScoutSettingsFrame.rows) do if r.setting.choices then row = r end end
    check("settings: the zone list is one choice row", row ~= nil)
    if row then
        row._scripts.OnClick(row)
        local first = ns.ZoneListMode()
        row._scripts.OnClick(row)
        local second = ns.ZoneListMode()
        row._scripts.OnClick(row)
        check("settings: the zone list steps Chat, Window, Off", first == "window" and second == "off" and ns.ZoneListMode() == "chat",
            tostring(first) .. " " .. tostring(second))
    end
    BeastScoutDB.zoneList = saveMode
end

print = realPrint
print(failures == 0 and "\nALL PASSED" or ("\n" .. failures .. " FAILED"))
os.exit(failures == 0 and 0 or 1)
