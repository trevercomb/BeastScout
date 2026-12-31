local _, ns = ...

-- Our own observations, so BeastScout can eventually stand on its own data.
-- Two sources, most trusted first:
--   tame: your new pet's spellbook right after Tame Beast (its speed comes
--         from the Faster/Slower Attack rank in it, see ns.TameSpeed)
--   lore: ability ranks read from the beast's tooltip after Beast Lore
-- And for speed only:
--   pet:  the Faster/Slower Attack of a pet you already have, for the beast it
--         was tamed from (see LearnPetSpeed)
-- A wild beast's own swing timer isn't recorded: the pet's comes from its
-- Faster/Slower Attack passive instead (see ns.PASSIVE_SPEED).
-- Stored in BeastScoutDB.npcs[npcId] = { name, family, levelMin, levelMax,
--   speed, speedSource, teaches = { {ability, rank} }, teachesSource,
--   rare = true for a rare spawn }.

local TAME_BEAST_SPELL_ID = 1515
local TRUST = { lore = 2, tame = 3 }

local function IsSecret(v)
    return issecretvalue and issecretvalue(v) or false
end
ns.IsSecret = IsSecret

function ns.NpcIdFromGUID(guid)
    if type(guid) ~= "string" or IsSecret(guid) then return nil end
    local unitType, _, _, _, _, npcId = strsplit("-", guid)
    if unitType ~= "Creature" then return nil end
    return tonumber(npcId)
end

-- A beast we could tame: has a creature family and isn't someone's pet.
function ns.IsWildBeast(unit)
    if not UnitExists(unit) or UnitPlayerControlled(unit) then return false end
    local family = ns.FamilyOf(unit) -- English key, in any client language
    if family == nil then return false end
    return true, family
end

local function Round(v)
    return math.floor(v * 100 + 0.5) / 100
end

local function CurrentZone()
    return ns.CurrentZoneName()
end

-- Where you're standing, as a spawn point: { zone, x, y } in map percent.
local function CurrentSpot()
    if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return nil end
    local ok, spot = pcall(function()
        local mapID = C_Map.GetBestMapForUnit("player")
        local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
        local info = mapID and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
        if not (pos and info and info.name) then return nil end
        local x, y = pos.x, pos.y
        if pos.GetXY then x, y = pos:GetXY() end
        if IsSecret(x) or IsSecret(y) or not x or x == 0 then return nil end
        -- English zone name when we know the map, so data matches in any language.
        return { ns.ZoneName(mapID) or info.name, Round(x * 100) , Round(y * 100) }
    end)
    return ok and spot or nil
end

ns.CurrentSpot = CurrentSpot

local function AddSpot(r, spot)
    if not spot then return end
    r.spots = r.spots or {}
    for _, s in ipairs(r.spots) do
        -- Same place within about 2% of the map: already known.
        if s[1] == spot[1] and math.abs(s[2] - spot[2]) + math.abs(s[3] - spot[3]) <= 2 then return end
    end
    if #r.spots < 4 then table.insert(r.spots, spot) end
end

-- zone and spot default to where you are now; a tame passes where it started.
local function Record(npcId, name, family, level, zone, spot)
    local db = BeastScoutDB.npcs
    local r = db[npcId] or {}
    db[npcId] = r
    -- In combat a unit's name and level can be secret values, which can't be
    -- compared or saved; keep what we knew.
    if IsSecret(name) then name = nil end
    if IsSecret(level) or type(level) ~= "number" then level = nil end
    r.name, r.family = name or r.name, family or r.family
    if level and level > 0 then
        r.levelMin = math.min(r.levelMin or level, level)
        r.levelMax = math.max(r.levelMax or level, level)
    end
    zone = zone or CurrentZone()
    if zone then
        r.zones = r.zones or {}
        local known = false
        for _, z in ipairs(r.zones) do known = known or z == zone end
        if not known and #r.zones < 3 then table.insert(r.zones, zone) end
    end
    AddSpot(r, spot or CurrentSpot())
    return r
end

-- A tamed pet's attack speed, from its full ability list: the Faster/Slower
-- Attack rank decides it, 2.0 with neither, nil when that rank's speed isn't
-- known yet. The live swing timer is never used: haste buffs reach pets too
-- (Might of Stormwind's 15% made a 2.0 crab read 1.7 in game, 2026-11-15).
function ns.TameSpeed(teaches)
    if not teaches or not next(teaches) then return nil end
    for _, t in ipairs(teaches) do
        local ranks = ns.PASSIVE_SPEED[t[1]]
        if ranks then return ranks[t[2]] end
    end
    return 2.0
end

-- Faster Attack ranks read by 0.11.0 to 0.13.14 (see WithoutRank in
-- Locale.lua): I and II read as 1, III as 2, IV and V as 5; VI and VII were
-- right. So a 2 was III. A 1 or a 5 could be either rank: the Hunter's
-- Handbook decides when it names one of them, otherwise the reading stays.
-- Returns a new list and whether anything changed.
function ns.FixOldRanks(npcId, teaches)
    if type(teaches) ~= "table" then return teaches, false end
    local handbook = ns.HANDBOOK and ns.HANDBOOK[npcId]
    local hbRank
    for _, t in ipairs(handbook and handbook.teaches or {}) do
        if t[1] == "Faster Attack" then hbRank = t[2] end
    end
    local out, changed = {}, false
    for _, t in ipairs(teaches) do
        local name, rank = t[1], t[2]
        if name == "Faster Attack" then
            local fixed = (rank == 2 and 3) or (rank == 1 and hbRank == 2 and 2)
                or (rank == 5 and hbRank == 4 and 4) or rank
            changed = changed or fixed ~= rank
            rank = fixed
        end
        out[#out + 1] = { name, rank }
    end
    return out, changed
end

-- Saved tame speeds from older versions came from the swing timer, buffs
-- and all: recompute them from the tamed ability list, or drop them.
function ns.FixTameSpeeds()
    for _, r in pairs(BeastScoutDB.npcs or {}) do
        if r.speedSource == "tame" then
            local speed = r.teachesSource == "tame" and ns.TameSpeed(r.teaches) or nil
            r.speed, r.speedSource = speed, speed and "tame" or nil
        end
    end
end

local function SetTeaches(r, found, source)
    if not next(found) then return false end
    local current = r.teachesSource and TRUST[r.teachesSource] or 0
    if TRUST[source] < current then return false end
    -- Beast Lore may show only part of the list, so lore merges into lore;
    -- a tame replaces everything since the spellbook is the full list.
    local merged = {}
    if source == r.teachesSource then
        for _, t in ipairs(r.teaches or {}) do merged[t[1]] = t[2] end
        local changed = false
        for ability, rank in pairs(found) do
            if merged[ability] ~= rank then changed = true end
        end
        if not changed then return false end
        if source == "tame" then merged = {} end
    end
    for ability, rank in pairs(found) do merged[ability] = rank end
    r.teaches = {}
    for ability, rank in pairs(merged) do table.insert(r.teaches, { ability, rank }) end
    table.sort(r.teaches, function(a, b) return a[1] < b[1] end)
    r.teachesSource = source
    return true
end

-- A rare spawn (silver dragon), read live from the unit.
local function IsRare(unit)
    local c = UnitClassification and UnitClassification(unit)
    return not IsSecret(c) and (c == "rare" or c == "rareelite")
end
ns.IsRare = IsRare

function ns.Observe(unit)
    local ok, family = ns.IsWildBeast(unit)
    if not ok then return end
    local npcId = ns.NpcIdFromGUID(UnitGUID(unit))
    if not npcId then return end
    local level = UnitLevel(unit)
    local r = Record(npcId, UnitName(unit), family, not IsSecret(level) and level or nil)
    if IsRare(unit) then r.rare = true end
    -- Older versions saved the wild swing timer; it's misleading, so drop it.
    if r.speedSource ~= "tame" and r.speedSource ~= "pet" then r.speed, r.speedSource = nil, nil end
end

-- "Bite 2", "Bite (Rank 2)", "Biss (Rang 2)", "Faster Attack III" -> rank.
-- The word before the number can be "Rank" in any language.
local ROMAN = { I = 1, II = 2, III = 3, IV = 4, V = 5, VI = 6, VII = 7, VIII = 8, IX = 9, X = 10 }

local function RankAfter(text, name)
    local s, e = text:find(name, 1, true)
    if not s then return nil end
    local tail = text:sub(e + 1)
    local n = tail:match("^%s*%(?(%d+)%f[^%d]") or tail:match("^%s*%(?[^%d%s%(%)]+%s*(%d+)%f[^%d]")
    if n then return tonumber(n) end
    local roman = tail:match("^%s*%(?([IVX]+)%f[^%a]") or tail:match("^%s*%(?[^%d%s%(%)]+%s+([IVX]+)%f[^%a]")
    return roman and ROMAN[roman]
end

-- A rank that ability really has (so "Bite deals 20 damage" isn't rank 20).
local function RealRank(ability, rank)
    local training = ns.TRAINING and ns.TRAINING[ability]
    if training and next(training.ranks) then return training.ranks[rank] ~= nil end
    return rank >= 1 and rank <= 10
end
ns.RealRank = RealRank

-- Finds abilities by their English or local name; found is keyed in English.
local function FindAbilities(text, found)
    for _, pair in ipairs(ns.AbilityNames()) do
        local name, ability = pair[1], pair[2]
        if not found[ability] then
            local rank = RankAfter(text, name)
            if rank and RealRank(ability, rank) then
                found[ability] = rank
                -- Blank it out so "Attack" inside "Faster Attack" can't match again.
                text = text:gsub(name:gsub("%p", "%%%0"), "", 1)
            end
        end
    end
end
ns.FindAbilities = FindAbilities

-- Read Beast Lore's ability lines off the tooltip. Our own lines carry
-- ns.IsOwnLine markers and are skipped so we never learn from ourselves.
function ns.ReadBeastLore(tooltip, unit)
    local ok, family = ns.IsWildBeast(unit)
    if not ok then return end
    local npcId = ns.NpcIdFromGUID(UnitGUID(unit))
    if not npcId then return end

    local found = {}
    local name = tooltip:GetName()
    ns.DumpLoreTooltip(tooltip, npcId)
    for i = 2, tooltip:NumLines() do
        local left = _G[name .. "TextLeft" .. i]
        local right = _G[name .. "TextRight" .. i]
        local readOk, text = pcall(function()
            local l, r = left and left:GetText(), right and right:GetText()
            if IsSecret(l) or IsSecret(r) or ns.IsOwnLine(l) then return nil end
            return (l or "") .. " " .. (r or "")
        end)
        if readOk and text then pcall(FindAbilities, text, found) end
    end
    if next(found) then
        if SetTeaches(Record(npcId, UnitName(unit), family), found, "lore") and ns.QueueShare then
            ns.QueueShare(npcId)
        end
    end
end

-- Taming --------------------------------------------------------------------

-- /beastscout debug: narrate the tame capture in chat.
function ns.Debug(...)
    if not (BeastScoutDB and BeastScoutDB.debug) then return end
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    print("|cffabd473BeastScout debug|r: " .. table.concat(parts, " "))
end
local Debug = ns.Debug

-- With debug on, for two minutes after a Beast Lore cast, print each new
-- tooltip build of a wild beast, so an unread Lore tooltip can be seen.
local BEAST_LORE_SPELL_ID = 1462
local loreAt, lastDump
function ns.DumpLoreTooltip(tooltip, npcId)
    if not (BeastScoutDB and BeastScoutDB.debug and loreAt and GetTime() - loreAt < 120) then return end
    local name, n = tooltip:GetName(), tooltip:NumLines()
    local key = npcId .. ":" .. n
    if key == lastDump then return end
    lastDump = key
    Debug("tooltip for", npcId, "has", n, "lines:")
    for i = 1, n do
        local left, right = _G[name .. "TextLeft" .. i], _G[name .. "TextRight" .. i]
        local l, r = left and left:GetText(), right and right:GetText()
        if IsSecret(l) or IsSecret(r) then
            Debug(" ", i, "(secret)")
        elseif not ns.IsOwnLine(l) then
            Debug(" ", i, tostring(l), r and ("| " .. r) or "")
        end
    end
end

local pending      -- the wild beast a Tame Beast cast is working on
local lastWild     -- the last wild beast you targeted, in case the target changes as the tame lands

local function Snapshot(unit)
    local ok, family = ns.IsWildBeast(unit)
    if not ok then return nil end
    local npcId = ns.NpcIdFromGUID(UnitGUID(unit))
    if not npcId then return nil end
    return { npcId = npcId, name = UnitName(unit), family = family, level = UnitLevel(unit), at = GetTime(),
        zone = CurrentZone(), spot = CurrentSpot() }
end

local function IsTameSpell(spellId)
    if spellId == TAME_BEAST_SPELL_ID then return true end
    local name = spellId and (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellId)
        or GetSpellInfo and GetSpellInfo(spellId))
    return name == "Tame Beast"
end

local function OnTameSpell(event, spellId)
    local channel = UnitChannelInfo and UnitChannelInfo("player")
    local isTame = IsTameSpell(spellId) or channel == "Tame Beast"
    Debug(event, "spell", spellId, "channel", channel, "tame:", isTame)
    if spellId == BEAST_LORE_SPELL_ID and event == "UNIT_SPELLCAST_SUCCEEDED" then
        loreAt, lastDump = GetTime(), nil
        if GameTooltip and GameTooltip:IsShown() then
            local _, unit = GameTooltip:GetUnit()
            local npcId = unit and not IsSecret(unit) and ns.NpcIdFromGUID(UnitGUID(unit))
            if npcId then ns.DumpLoreTooltip(GameTooltip, npcId) end
        end
    end
    if not isTame then return end
    -- A tame that didn't land: forget it, or calling your old pet within the
    -- minute would be recorded as this beast's tame. FAILED also fires when
    -- you press the key again mid-channel, so only count it when not channeling.
    if event == "UNIT_SPELLCAST_INTERRUPTED"
            or (event == "UNIT_SPELLCAST_FAILED" and not (UnitChannelInfo and UnitChannelInfo("player"))) then
        if pending then Debug("tame of", pending.name, "didn't land") end
        pending = nil
        return
    end
    -- A new cast starts over; later events of the same cast keep its target.
    if event ~= "UNIT_SPELLCAST_SENT" and pending and GetTime() - pending.at < 30 then return end

    local beast = Snapshot("target")
    if not beast and lastWild and GetTime() - lastWild.at < 30 then beast = lastWild end
    if not beast then
        Debug("tame cast seen, but no wild beast targeted")
        return
    end
    beast.oldPet, beast.at = UnitGUID("pet"), GetTime()
    pending = beast
    Debug("taming", beast.name, beast.npcId, beast.family)
end

-- The pet's spells as "name subtext", and each one's icon (same order).
local function PetSpellbook()
    local spells, icons = {}, {}
    local count = C_SpellBook and C_SpellBook.HasPetSpells and C_SpellBook.HasPetSpells()
        or HasPetSpells and HasPetSpells()
    for i = 1, tonumber(count) or 0 do
        local name, sub, icon
        if C_SpellBook and C_SpellBook.GetSpellBookItemName then
            name, sub = C_SpellBook.GetSpellBookItemName(i, Enum.SpellBookSpellBank.Pet)
            icon = C_SpellBook.GetSpellBookItemTexture and C_SpellBook.GetSpellBookItemTexture(i, Enum.SpellBookSpellBank.Pet)
        else
            name, sub = GetSpellBookItemName(i, BOOKTYPE_PET or "pet")
            icon = GetSpellTexture and GetSpellTexture(i, BOOKTYPE_PET or "pet")
        end
        if name then
            table.insert(spells, name .. " " .. (sub or ""))
            icons[#spells] = (icon and not IsSecret(icon)) and icon or false
        end
    end
    return spells, icons
end
ns.PetSpellbook = PetSpellbook

-- The passives by icon, for clients whose own names for them we can't match.
-- Tames on Spanish and Russian clients recorded Starving Mountain Lion
-- (Faster Attack VI on English ones) with no passive at all, while the same
-- Spanish player's Mountain Lion read Faster Attack IV: there the game's name
-- for one rank doesn't always match its name for another. Every rank has the
-- same icon, and so do both passives (Faster Attack I and II and Slower
-- Attack II all show 132150, checked in game 2026-11-26), so the icon only
-- says "a passive"; the rank is the numeral at the end of the name. Which
-- passive: only bears learn Slower Attack, and it only has ranks I and II;
-- otherwise the swing timer tells (Slower Attack swings slower than 2.0, even
-- under a 15% haste buff: 2.13; Faster Attack faster).
local PASSIVE_ICON_SPELL = 1263099 -- Faster Attack I

local function SpellIcon(id)
    local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id)
        or GetSpellTexture and GetSpellTexture(id)
    if icon and not IsSecret(icon) then return icon end
end

-- "Ataque veloz VI", "Ataque veloz (Rango 6)" -> 6.
local function TrailingRank(text)
    text = text:gsub("%s+$", ""):gsub("%)$", "")
    local roman = text:match("[%s%(]([IVX]+)$")
    if roman then return ROMAN[roman] end
    return tonumber(text:match("[%s%(](%d+)$") or "")
end

local function Learns(family, ability)
    local training = ns.TRAINING and ns.TRAINING[ability]
    if not (training and training.families) then return true end
    for _, f in ipairs(training.families) do
        if f == family then return true end
    end
    return false
end

-- Which passive a rank on this pet is, or nil when it can't tell.
local function WhichPassive(rank, family, swing)
    if family and not ns.FAMILIES[family] then family = nil end -- a name we couldn't translate
    local options = {}
    for _, ability in ipairs({ "Faster Attack", "Slower Attack" }) do
        if RealRank(ability, rank) and (not family or Learns(family, ability)) then
            options[#options + 1] = ability
        end
    end
    if #options == 1 then return options[1] end
    if #options == 0 or type(swing) ~= "number" or IsSecret(swing) or swing <= 0 then return nil end
    if swing > 2.05 then return "Slower Attack" end
    if swing < 1.95 then return "Faster Attack" end
end

-- Returns true when the pet has a passive we couldn't name.
local function FindPassiveByIcon(spells, icons, found, family, swing)
    if found["Faster Attack"] or found["Slower Attack"] then return end
    local icon = SpellIcon(PASSIVE_ICON_SPELL)
    if not icon then return end
    for i, text in ipairs(spells) do
        if icons[i] and icons[i] == icon then
            local rank = TrailingRank(text)
            local ability = rank and WhichPassive(rank, family, swing)
            if ability then
                found[ability] = rank
                return
            end
            return true
        end
    end
end

-- What the pet out knows, keyed in English ({ [ability] = rank }), and its
-- spellbook as read. The third value is true when it has a Faster or Slower
-- Attack we couldn't read, so "no passive" can't be trusted.
function ns.ReadPetAbilities()
    local spells, icons = PetSpellbook()
    local found = {}
    for _, spell in ipairs(spells) do FindAbilities(spell, found) end
    local unread
    if next(icons) then
        unread = FindPassiveByIcon(spells, icons, found, ns.FamilyOf("pet"), UnitAttackSpeed and UnitAttackSpeed("pet"))
    end
    return found, spells, unread
end

-- The pet and its spellbook show up a moment after the tame lands. On the
-- last try, record the tame even if no ability was readable.
local function TryCaptureTame(final)
    if not pending or GetTime() - pending.at > 60 then pending = nil return true end
    if not UnitExists("pet") then Debug("no pet yet") return false end
    local petGuid = UnitGUID("pet")
    if petGuid == pending.oldPet then Debug("still the old pet") return false end
    -- Pet GUIDs can't tell a new tame from a called pet: in Forever every
    -- hunter pet's GUID carries creature ID 165189 (seen 2026-11-22, taming 628).
    local petFamily = ns.FamilyOf("pet")
    if petFamily ~= pending.family then
        Debug("pet family", petFamily, "isn't", pending.family)
        return false
    end

    local found, spells = ns.ReadPetAbilities()
    Debug("pet spellbook:", #spells > 0 and table.concat(spells, ", ") or "(empty)")
    if not next(found) and not final then return false end

    local r = Record(pending.npcId, pending.name, pending.family, pending.level, pending.zone, pending.spot)
    if SetTeaches(r, found, "tame") or r.teachesSource == "tame" then
        local speed = ns.TameSpeed(r.teaches)
        r.speed, r.speedSource = speed, speed and "tame" or nil
    end
    Debug("pet swing timer", UnitAttackSpeed("pet"), "(not recorded; speed comes from the passive)")
    ns.LinkTame(pending.npcId, petGuid, UnitName("pet"), petFamily)
    print("|cffabd473BeastScout|r: " .. ns.T("recorded tame of %s.", pending.name))
    if ns.QueueShare then ns.QueueShare(pending.npcId) end
    pending = nil
    return true
end

local capturing -- UNIT_PET can fire more than once per tame; run one retry chain

local function ScheduleTameCapture()
    Debug("UNIT_PET, pet:", UnitGUID("pet"), "waiting for tame:", pending and pending.name)
    if not pending or capturing then return end
    capturing = true
    local function Try(attempt)
        local ok, done = pcall(TryCaptureTame, attempt == 5)
        if not ok then Debug("capture error:", done) end
        if (not ok or not done) and attempt < 5 then
            C_Timer.After(attempt * 0.75, function() Try(attempt + 1) end)
        else
            capturing = false
        end
    end
    C_Timer.After(0.35, function() Try(1) end)
end

-- Your pets --------------------------------------------------------------------------
-- The game only shows a pet's skills while it's summoned, so remember each
-- pet whenever it's out: BeastScoutDB.pets[key] = { name, family, level,
-- known = { [ability] = rank }, petNumber, owner }. A pet's GUID can change
-- between summons, but the game gives each pet a number that never changes,
-- not even on a rename (C_StableInfo's petNumber), so the key is that number
-- and the owning character: "#7|Sylvia Featherstep" (the saved data is shared
-- by every character on the account, and each has its own numbers). Without a
-- number (older records, a game without C_StableInfo) the key is
-- "name|family".

-- The character playing, by first and last name: Forever's realm name isn't
-- stable (empty for a whole session, or "CAMWOW US1 Realm 3 PvE"), so it's
-- left out. The last name shows a moment after login, so until then this is
-- nil and nothing is saved under a partial name; a character with no last
-- name is taken by its first name once it's had CHAR_NAME_WAIT seconds.
local CHAR_NAME_WAIT = 20
local charNameSince

local function Usable(v)
    return type(v) == "string" and v ~= "" and not IsSecret(v)
end

function ns.CharKey()
    local first, second
    if UnitFullName then first, second = UnitFullName("player") end
    if not Usable(first) then first = UnitName and UnitName("player") end
    if not Usable(first) then return nil end
    if first:find(" ", 1, true) then return first end -- "Sylvia Featherstep"
    local realm = GetRealmName and GetRealmName()
    if Usable(second) and second ~= realm then return first .. " " .. second end -- "Sylvia", "Featherstep"
    local full = GetUnitName and GetUnitName("player", true)
    if Usable(full) and full:find(" ", 1, true) and not full:find("-", 1, true) then return full end
    charNameSince = charNameSince or GetTime()
    if GetTime() - charNameSince >= CHAR_NAME_WAIT then return first end
    return nil
end

-- Owners saved as "Name - Realm" (before 0.14.19, never released) become
-- the full name.
local function AdoptOldOwners(me)
    local first = UnitName and UnitName("player")
    if not (me and Usable(first)) then return end
    for _, r in pairs(BeastScoutDB.pets or {}) do
        if type(r.owner) == "string" and r.owner:sub(1, #first + 3) == first .. " - " then r.owner = me end
    end
end

function ns.PetKey(name, family, number, owner)
    if number then return "#" .. number .. "|" .. tostring(owner or ns.CharKey()) end
    return tostring(name) .. "|" .. tostring(family)
end

-- The number of the pet that's out: the stable's slot 1 is that pet (slots
-- shift as pets are dismissed), so its name and level must match the unit.
function ns.OutPetNumber(name, level)
    local get = C_StableInfo and C_StableInfo.GetStablePetInfo
    if not get then return nil end
    local ok, info = pcall(get, 1)
    if not ok or type(info) ~= "table" then return nil end
    local number = info.petNumber
    for _, v in ipairs({ number or false, info.name or false, info.level or false }) do
        if IsSecret(v) then return nil end
    end
    if type(number) ~= "number" or info.name ~= name or (info.level and info.level ~= level) then return nil end
    return number
end

-- The key of the pet that's out, its number and owner; nil while the
-- character's name isn't known yet. Without a number from the stable (slot 1
-- can still show the old level right after a level-up), this character's one
-- numbered record with that name and family is the pet's.
local function OutKey(name, family, level)
    local owner = ns.CharKey()
    if not owner then return nil end
    local number = ns.OutPetNumber(name, level)
    if number then return ns.PetKey(name, family, number, owner), number, owner end
    local found
    for key, r in pairs(BeastScoutDB.pets or {}) do
        if r.petNumber and r.owner == owner and r.name == name and r.family == family then
            if found then found = nil break end
            found = key
        end
    end
    if found then return found, BeastScoutDB.pets[found].petNumber, owner end
    return ns.PetKey(name, family), nil, owner
end

function ns.OutPetKey()
    if not UnitExists("pet") then return nil end
    local name, family, level = UnitName("pet"), ns.FamilyOf("pet"), UnitLevel("pet")
    if not name or IsSecret(name) or not family or IsSecret(level) then return nil end
    return (OutKey(name, family, level))
end

-- A record belongs to the character playing (or to nobody yet: saved
-- before owners were kept).
function ns.PetIsMine(r)
    return r.owner == nil or r.owner == ns.CharKey()
end

-- Fresh tames: in case a tame's passive was read wrong (until 0.13.15 every
-- Faster Attack II and III was, see WithoutRank in Locale.lua), each tame
-- remembers its pet: BeastScoutDB.tamedPets[npcId] = { guid, key, at }, and
-- later readings of that pet correct the tame's Faster/Slower Attack. The
-- link follows the pet by GUID (a rename while it's out) or by name and
-- family (a summon with a new GUID), and lasts TAME_LINK_DAYS.
local TAME_LINK_DAYS = 14
local PASSIVES = { "Faster Attack", "Slower Attack" }

function ns.LinkTame(npcId, guid, name, family)
    if not npcId or IsSecret(guid) or IsSecret(name) then return end
    BeastScoutDB.tamedPets = BeastScoutDB.tamedPets or {}
    local key = ns.PetKey(name, family)
    -- Two fresh bears are both "Bear": a name can only point at the newest.
    for id, link in pairs(BeastScoutDB.tamedPets) do
        if link.key == key then BeastScoutDB.tamedPets[id] = nil end
    end
    BeastScoutDB.tamedPets[npcId] = { guid = guid, key = key, at = time and time() or 0 }
end

local function PassiveOf(found)
    for _, p in ipairs(PASSIVES) do
        if found[p] then return p, found[p] end
    end
end

-- Correct the tame this pet came from, if its passive now reads differently.
local function CheckTamedPet(guid, key, known)
    local now = time and time() or 0
    local passive, rank = PassiveOf(known)
    local links, byGuid, byKey = BeastScoutDB.tamedPets or {}, nil, nil
    for id, link in pairs(links) do
        if now - (link.at or 0) > TAME_LINK_DAYS * 86400 then
            links[id] = nil
        elseif guid and link.guid == guid then
            byGuid = id
        elseif link.key == key then
            byKey = id
        end
    end
    local npcId = byGuid or byKey
    if npcId then
        local link = links[npcId]
        link.guid, link.key = guid or link.guid, key
        local r = BeastScoutDB.npcs[npcId]
        -- A tame still being recorded: the pet out is the new one, and may
        -- share an old tame's default name ("Cat"), so correct nothing yet.
        local taming = pending and GetTime() - pending.at < 60
        if passive and r and r.teachesSource == "tame" and not taming then
            local teaches, old, oldName, oldRank = {}, nil, nil, nil
            for _, t in ipairs(r.teaches or {}) do
                if t[1] == "Faster Attack" or t[1] == "Slower Attack" then
                    old, oldName, oldRank = t[1] .. " " .. t[2], t[1], t[2]
                else
                    teaches[#teaches + 1] = t
                end
            end
            -- Misreads were one rank off (or no passive at all); anything
            -- further is a different pet that took over the name.
            local plausible = not old or (oldName == passive and math.abs(oldRank - rank) == 1)
            if old ~= passive .. " " .. rank and plausible then
                teaches[#teaches + 1] = { passive, rank }
                table.sort(teaches, function(a, b) return a[1] < b[1] end)
                r.teaches = teaches
                r.speed = ns.TameSpeed(teaches)
                r.speedSource = r.speed and "tame" or nil
                local shown = old and (ns.AbilityLabel(oldName) .. " " .. oldRank) or ns.T("no passive")
                print("|cffabd473BeastScout|r: " .. ns.T("corrected your tame of %s: %s (it showed %s at first).",
                    tostring(r.name), ns.AbilityLabel(passive) .. " " .. rank
                    .. (r.speed and ns.T(", attack speed %s", tostring(r.speed)) or ""), shown))
                if ns.QueueShare then ns.QueueShare(npcId) end
            end
        end
    end
end
ns.CheckTamedPet = CheckTamedPet

-- The beast behind a pet you already have: C_StableInfo's slot 1 is the pet
-- that's out, and its creatureID is the beast it was tamed from (checked in
-- game 2026-12-22: Buffy 2385 Feral Mountain Lion, River 259388 Mystmane).
-- Returns npcId, or nil unless it's clearly the same pet as the unit.
local function PetOrigin(name, level)
    local get = C_StableInfo and C_StableInfo.GetStablePetInfo
    if not get then return nil end
    local ok, info = pcall(get, 1)
    if not ok or type(info) ~= "table" then return nil end
    local id = info.creatureID
    for _, v in ipairs({ id or false, info.name or false, info.level or false }) do
        if IsSecret(v) then return nil end
    end
    if type(id) ~= "number" or info.name ~= name or info.level ~= level then return nil end
    return id
end

-- What we call a beast, when some source knows it as this family.
local function BeastName(npcId, family)
    for _, layer in ipairs({ ns.HANDBOOK or {}, ns.COMMUNITY or {}, BeastScoutDB.npcs, BeastScoutDB.guild or {} }) do
        local r = layer[npcId]
        if r and r.name and r.family then return r.family == family and r.name or nil end
    end
end

-- Faster and Slower Attack only come with the tame and can't be trained, so
-- any pet shows its beast's attack speed, however long ago it was tamed. Its
-- other skills may have been trained since, so only the speed is recorded,
-- and never over a tame you recorded. Right after a summon the stable or the
-- spellbook can still show the last pet, so it takes two readings that agree,
-- PET_SPEED_WAIT seconds apart.
local PET_SPEED_WAIT = 4
local petReading

local function LearnPetSpeed(guid, name, family, level, known, unread)
    if not guid or not next(known) or unread then return end
    if pending and GetTime() - pending.at < 60 then return end -- a tame being recorded
    local npcId = PetOrigin(name, level)
    local beast = npcId and BeastName(npcId, family)
    if not beast then return end
    local r = BeastScoutDB.npcs[npcId]
    if r and (r.teachesSource == "tame" or r.speedSource == "tame") then return end
    local passive, rank = PassiveOf(known)
    local speed = ns.TameSpeed(passive and { { passive, rank } } or { { "", 0 } })
    if not speed or (r and r.speedSource == "pet" and r.speed == speed) then return end
    -- A passive doesn't go away: one missing now was just not listed yet.
    if not passive and r and r.speedSource == "pet" then return end

    local key = table.concat({ guid, npcId, speed }, "|")
    if not petReading or petReading.key ~= key then
        petReading = { key = key, at = GetTime() }
        ns.RecheckPet(PET_SPEED_WAIT + 1)
        return
    end
    if GetTime() - petReading.at < PET_SPEED_WAIT then
        ns.RecheckPet(PET_SPEED_WAIT + 1)
        return
    end
    petReading = nil
    if not r then
        r = { name = beast, family = family }
        BeastScoutDB.npcs[npcId] = r
    end
    r.name, r.family = r.name or beast, r.family or family
    r.speed, r.speedSource = speed, "pet"
    print("|cffabd473BeastScout|r: " .. ns.T("recorded %s's attack speed from your pet %s: %s.", beast, name, tostring(speed)))
    if ns.QueueShare then ns.QueueShare(npcId) end
end

-- Read the pet again a moment after something may have changed it. The
-- spellbook can show a fresh tame's real passive rank minutes later with no
-- summon, fight or level in between (a Juvenile Snow Leopard, 2026-11-24), so
-- this also runs when the pet's spellbook or bar updates and after a reload.
-- Bursts of events share one read.
local recheckQueued
function ns.RecheckPet(delay)
    if recheckQueued or not C_Timer then return end
    recheckQueued = true
    C_Timer.After(delay or 1, function()
        recheckQueued = false
        pcall(ns.MeasurePet)
        pcall(ns.RememberPet)
    end)
end

-- A pet that changes its name keeps everything BeastScout knows about it:
-- its record, its hidden skills, the Beast Training reading and a fresh
-- tame's link move from the old key to the new one.
function ns.MovePet(oldKey, newKey)
    if not oldKey or oldKey == newKey then return end
    local pets = BeastScoutDB.pets or {}
    if pets[oldKey] and not pets[newKey] then pets[newKey] = pets[oldKey] end
    pets[oldKey] = nil
    local ignore = BeastScoutDB.ignore
    if ignore and ignore[oldKey] then
        ignore[newKey] = ignore[newKey] or {}
        for ability in pairs(ignore[oldKey]) do ignore[newKey][ability] = true end
        ignore[oldKey] = nil
    end
    local trainer = ns.Trainer()
    if trainer and trainer.pet == oldKey then trainer.pet = newKey end
    for _, link in pairs(BeastScoutDB.tamedPets or {}) do
        if link.key == oldKey then link.key = newKey end
    end
end

-- Renaming at the game's prompt: the pet's old name is still on it when
-- PetRename is called, and the new one shows a moment later. The next
-- reading of the pet under the new name moves its record over.
local renaming -- { key = old key, name = new name, family, at }
function ns.OnPetRename(newName)
    if not UnitExists("pet") or type(newName) ~= "string" or newName == "" then return end
    local oldName, family = UnitName("pet"), ns.FamilyOf("pet")
    if not oldName or IsSecret(oldName) or not family or oldName == newName then return end
    renaming = { key = ns.OutPetKey() or ns.PetKey(oldName, family), name = newName, family = family, at = GetTime() }
    ns.RecheckPet(1)
end

local nameRetries = 0
function ns.RememberPet()
    if not UnitExists("pet") then return end
    local name, family, level = UnitName("pet"), ns.FamilyOf("pet"), UnitLevel("pet")
    if not name or IsSecret(name) or not family or IsSecret(level) then return end
    local known, _, unread = ns.ReadPetAbilities()
    BeastScoutDB.pets = BeastScoutDB.pets or {}
    local key, number, owner = OutKey(name, family, level)
    local guid = UnitGUID("pet")
    guid = not IsSecret(guid) and guid or nil
    if not key then
        -- The character's full name isn't known yet: read the pet again in a
        -- moment (a few times; the pet's own events read it again later too).
        CheckTamedPet(guid, ns.PetKey(name, family), known)
        LearnPetSpeed(guid, name, family, level, known, unread)
        nameRetries = nameRetries + 1
        if nameRetries <= 6 then ns.RecheckPet(5) end
        return
    end
    AdoptOldOwners(owner)
    if renaming and GetTime() - renaming.at > 120 then renaming = nil end
    if renaming and renaming.name == name and renaming.family == family then
        ns.MovePet(renaming.key, key)
        renaming = nil
    end
    -- A record by name and family (from before numbers were kept, or read
    -- while the stable lagged) is this pet's once its number is known, if no
    -- other character owns it: it moves over, or goes if the pet has one.
    local loose = ns.PetKey(name, family)
    local old = BeastScoutDB.pets[loose]
    if number and loose ~= key and old and ns.PetIsMine(old) then ns.MovePet(loose, key) end
    -- seen: when it was last out, so pets you've let go stop getting upgrade hints.
    BeastScoutDB.pets[key] = { name = name, family = family, level = level, known = known, seen = time and time() or nil,
        petNumber = number, owner = owner }
    CheckTamedPet(guid, key, known)
    LearnPetSpeed(guid, name, family, level, known, unread)
end

-- Your stable -------------------------------------------------------------------------
-- The game lists every pet you own (C_StableInfo, readable away from the
-- stable too), each with a petNumber that never changes, not even on a rename.
-- Each record keeps its pet's number (BeastScoutDB.pets[key].petNumber), so a
-- renamed pet's record follows it and two pets with the same name stay apart.
-- Records from before numbers were kept match by name and family. Pets the
-- list doesn't have any more are forgotten, so upgrade hints cover only pets
-- you have.

-- { { name, family, petNumber } } for every pet you own, or nil when the game
-- gives no list. family is the English key, or nil when BeastScout doesn't
-- know the game's word for it yet.
local function StableList()
    local list = {}
    local function Add(name, family, number)
        if type(name) == "string" and name ~= "" and not IsSecret(name) and not IsSecret(family) then
            -- The stable names the family in the game's language; it only counts
            -- once BeastScout knows its English key, so a wrong guess never drops a pet.
            local english = type(family) == "string" and ns.EnglishFamily(family) or nil
            if IsSecret(number) or type(number) ~= "number" then number = nil end
            list[#list + 1] = { name = name, family = english and ns.FAMILIES[english] and english or nil, petNumber = number }
        end
    end
    if C_StableInfo and C_StableInfo.GetStablePetInfo then
        -- Empty slots can sit between pets, and the pet that's out moves
        -- between slots, so read them all.
        for slot = 1, 40 do
            local ok, info = pcall(C_StableInfo.GetStablePetInfo, slot)
            if ok and type(info) == "table" then Add(info.name, info.familyName or info.family, info.petNumber) end
        end
    end
    if #list == 0 and GetStablePetInfo then
        -- Classic: index 0 is the pet that's out; returns icon, name, level, family.
        local slots = GetNumStableSlots and GetNumStableSlots() or 4
        for i = 0, math.max(slots, 1) do
            local ok, _, name, _, family = pcall(GetStablePetInfo, i)
            if ok then Add(name, family) end
        end
    end
    if #list > 0 then return list end
end
ns.StableList = StableList

-- Give each of the list's pets its numbered record: a record from before
-- numbers were kept (by name and family, or by name alone while the
-- family's word isn't known, if only one record has it) moves to the
-- pet's number; a numbered one takes the pet's name, which follows a rename.
local function LearnNumbers(list)
    local pets, me = BeastScoutDB.pets, ns.CharKey()
    for _, p in ipairs(list) do
        if p.petNumber then
            local key = ns.PetKey(p.name, p.family, p.petNumber, me)
            local r = pets[key]
            if not r then
                local oldKey
                if p.family then
                    local old = pets[ns.PetKey(p.name, p.family)]
                    if old and ns.PetIsMine(old) then oldKey = ns.PetKey(p.name, p.family) end
                else
                    for k, old in pairs(pets) do
                        if old.name == p.name and not old.petNumber and ns.PetIsMine(old) then
                            if oldKey then oldKey = nil break end
                            oldKey = k
                        end
                    end
                end
                if oldKey then
                    ns.MovePet(oldKey, key)
                    r = pets[key]
                end
            end
            if r then
                r.petNumber, r.owner, r.name = p.petNumber, me, p.name
                r.family = p.family or r.family
                -- A leftover record by name and family (read while the stable lagged) goes.
                local loose = p.family and ns.PetKey(p.name, p.family)
                local old = loose and pets[loose]
                if old and not old.petNumber and ns.PetIsMine(old) then ns.MovePet(loose, key) end
            end
        end
    end
end

-- One of this character's records is one of the list's pets.
local function Owned(list, r)
    for _, p in ipairs(list) do
        if r.petNumber then
            if p.petNumber == r.petNumber then return true end
        elseif p.name == r.name and (not p.family or not r.family or p.family == r.family) then
            return true
        end
    end
end

local function Signature(list)
    local names = {}
    for _, p in ipairs(list) do names[#names + 1] = tostring(p.petNumber or "") .. ":" .. p.name end
    table.sort(names)
    return table.concat(names, ",")
end

-- A list read while the game is still loading it can hold only the pet
-- that's out, so pets are forgotten only when two readings a moment apart
-- agree, and a list with a single pet only counts at the stable itself.
local stableOpen
local syncQueued
function ns.SyncStable(now)
    if not BeastScoutDB.pets then return end
    -- Whose stable it is: wait for the character's full name.
    local me = ns.CharKey()
    if not me then return end
    local first = StableList()
    if not first then return end
    AdoptOldOwners(me)
    LearnNumbers(first)
    local function Prune(list)
        if #list < 2 and not stableOpen then return end
        local gone = {}
        -- Only this character's own records: another hunter's pets aren't in
        -- this stable, and a record with no owner yet waits until its pet is
        -- seen again.
        local me, outKey = ns.CharKey(), ns.OutPetKey()
        for key, r in pairs(BeastScoutDB.pets) do
            if me and r.owner == me and key ~= outKey and not Owned(list, r) then
                gone[#gone + 1] = r.name
                BeastScoutDB.pets[key] = nil
            end
        end
        if #gone > 0 then
            table.sort(gone)
            print("|cffabd473BeastScout|r: " .. ns.T("forgot pets that aren't in your stable any more: %s.", table.concat(gone, ", ")))
        end
        return gone
    end
    if now or not C_Timer then return Prune(first) end
    if syncQueued then return end
    syncQueued = true
    C_Timer.After(2, function()
        syncQueued = false
        local second = StableList()
        if second and Signature(second) == Signature(first) then pcall(Prune, second) end
    end)
end

function ns.OnStableWindow(open)
    stableOpen = open
end

-- Pet stats ----------------------------------------------------------------------
-- Family health/armor bonuses aren't published for Forever, so measure them:
-- BeastScoutDB.petStats[family][petLevel] = { health, armor, loyalty, name,
-- hunterStamina, hunterArmor }. Keep the lowest reading, since buffs only ever
-- add. A new lowest reading is shared, so every hunter's pets help work out
-- each family's bonuses. The hunter's own stamina and armor at that moment go
-- with it: Forever pets seem to inherit part of them (0.13.12), and without
-- them readings from different hunters can't be compared.

-- Your stamina and total armor right now, or nil.
function ns.HunterStats()
    local stamina = UnitStat and select(2, UnitStat("player", 3))
    local armor = UnitArmor and select(2, UnitArmor("player"))
    if IsSecret(stamina) or IsSecret(armor) then return nil end
    return tonumber(stamina), tonumber(armor)
end

function ns.MeasurePet()
    if not UnitExists("pet") or UnitAffectingCombat("pet") then return end
    local family, level = ns.FamilyOf("pet"), UnitLevel("pet")
    local health = UnitHealthMax("pet")
    local armor = UnitArmor and UnitArmor("pet") -- first value is base armor, without buffs
    for _, v in ipairs({ family, level, health, armor or 0 }) do
        if IsSecret(v) then return end
    end
    if not family or not level or level < 1 or not health or health < 1 then return end

    BeastScoutDB.petStats = BeastScoutDB.petStats or {}
    local byLevel = BeastScoutDB.petStats[family] or {}
    BeastScoutDB.petStats[family] = byLevel
    local s = byLevel[level] or {}
    byLevel[level] = s
    local changed = false
    local hStamina, hArmor = ns.HunterStats()
    if not s.health or health < s.health then
        s.health, s.hunterStamina, changed = health, hStamina, true
    end
    if armor and armor > 0 and (not s.armor or armor < s.armor) then
        s.armor, s.hunterArmor, changed = armor, hArmor, true
    end
    local loyalty = ns.PetLoyalty and select(2, ns.PetLoyalty())
    if changed and loyalty and not IsSecret(loyalty) then s.loyalty = loyalty end
    s.name = UnitName("pet")
    if changed and ns.QueueStatShare then ns.QueueStatShare(family, level) end
end

-- Rare alert -----------------------------------------------------------------------
-- A rare tameable beast's nameplate appearing: a sound, a raid-warning style
-- message and a chat line. The rare mark comes from the unit itself, so it
-- works for rares nobody has recorded yet. Nameplates only show for enemies
-- fairly close by, and only with enemy nameplates turned on (V).
local HEADER = "|cffabd473BeastScout|r"
local REALERT_SECONDS = 300
local alerted = {}

function ns.RareAlertOn()
    return BeastScoutDB.rareAlert ~= false
end

function ns.ToggleRareAlert()
    BeastScoutDB.rareAlert = not ns.RareAlertOn()
    return ns.RareAlertOn()
end

-- Some beasts in a pet family can't be tamed (a quest or event rare, say).
-- Known tameable: in the Hunter's Handbook, or tamed by you or by players
-- whose data is bundled. In-game shares don't count, so one fake report
-- can't make an untameable rare ring the alarm.
local function KnownTameable(npcId)
    if ns.HANDBOOK and ns.HANDBOOK[npcId] then return true end
    for _, layer in ipairs({ BeastScoutDB.npcs, ns.COMMUNITY or {} }) do
        local r = layer[npcId]
        if r and (r.teachesSource == "tame" or r.speedSource == "tame" or r.speedSource == "pet") then return true end
    end
    return false
end
ns.KnownTameable = KnownTameable

-- test: /beastscout alert test, the whole alert for your target as if it
-- were rare (it isn't saved as rare, and the 5 minute wait doesn't apply).
function ns.OnNameplate(unit, test)
    if not test and not ns.RareAlertOn() then return end
    local rare = IsRare(unit)
    -- Beasts on your wishlist ring it too; only rares and wishes are looked up.
    if not test and not rare and not next(BeastScoutDB.wishlist or {}) then return end
    if not test and UnitIsDead and UnitIsDead(unit) then return end
    local ok, family = ns.IsWildBeast(unit)
    local npcId = ok and ns.NpcIdFromGUID(UnitGUID(unit))
    if not npcId then return false end
    local wished = ns.OnWishlist and ns.OnWishlist(npcId)
    if not test and not rare and not wished then return end
    if not test then
        if alerted[npcId] and GetTime() - alerted[npcId] < REALERT_SECONDS then return end
        alerted[npcId] = GetTime()
    end
    local tameable = KnownTameable(npcId) or wished -- you asked to hear about it
    ns.Observe(unit) -- remembers it (as rare when it is), with a spawn point near you
    if ns.NOT_HUNTER and not test then return end -- gathered, but no alarm
    local level = UnitLevel(unit)
    local text = ns.T((wished and not rare) and "wishlist %s nearby: %s" or "rare %s nearby: %s",
        ns.FamilyLabel(family), tostring(UnitName(unit)))
        .. ((not IsSecret(level) and level and level > 0) and ns.T(" (level %s)", tostring(level)) or "")
    if test then text = ns.T("test: %s", text) end
    if not tameable then
        -- Not known to be tameable: just a quiet chat line, no alarm.
        print(HEADER .. ": " .. ns.T("%s. Not in the Hunter's Handbook, so it may not be tameable.", text))
        return
    end
    if PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master") end
    if RaidNotice_AddMessage and RaidWarningFrame then
        pcall(RaidNotice_AddMessage, RaidWarningFrame, "BeastScout: " .. text, ChatTypeInfo and ChatTypeInfo.RAID_WARNING)
    end
    print(HEADER .. ": " .. text .. ".")
end

function ns.StartCollecting(frame)
    ns.FixTameSpeeds()
    pcall(frame.RegisterEvent, frame, "NAME_PLATE_UNIT_ADDED")
    frame:RegisterEvent("PLAYER_TARGET_CHANGED")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START",
        "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "UNIT_PET" }) do
        frame:RegisterUnitEvent(event, "player")
    end
    frame:RegisterUnitEvent("UNIT_LEVEL", "pet")
    -- A rename shows on the pet a moment after the game's prompt.
    pcall(frame.RegisterUnitEvent, frame, "UNIT_NAME_UPDATE", "pet")
    if hooksecurefunc and PetRename then hooksecurefunc("PetRename", function(name) pcall(ns.OnPetRename, name) end) end
    -- The pet list can be read away from the stable too: check it once after login.
    if C_Timer then C_Timer.After(10, function() pcall(ns.SyncStable) end) end
    -- The stable window: forget pets you no longer have.
    for _, event in ipairs({ "PET_STABLE_SHOW", "PET_STABLE_UPDATE", "PET_STABLE_CLOSED" }) do
        pcall(frame.RegisterEvent, frame, event)
    end
    -- The pet's spellbook filling in or changing (unknown names are skipped).
    for _, event in ipairs({ "PET_BAR_UPDATE", "SPELLS_CHANGED" }) do
        pcall(frame.RegisterEvent, frame, event)
    end
    -- A pet that's already out after a login or /reload.
    ns.RecheckPet(5)
    -- Beasts here that would upgrade your pets: on arrival in a zone, and
    -- once after login (after the login chat, so it isn't lost).
    pcall(frame.RegisterEvent, frame, "ZONE_CHANGED_NEW_AREA")
    -- Vendors' food, for find food (Food.lua).
    pcall(frame.RegisterEvent, frame, "MERCHANT_SHOW")
    -- Bag food: learn its kind from the pet you have out (Food.lua).
    pcall(frame.RegisterEvent, frame, "BAG_UPDATE_DELAYED")
    C_Timer.After(6, function() pcall(ns.LearnBagFood) end)
    C_Timer.After(10, function() pcall(ns.AnnounceZoneUpgrades) end)
    -- Beast Training window events (Classic names); unknown ones are skipped.
    for _, event in ipairs({ "CRAFT_SHOW", "CRAFT_UPDATE", "TRAINER_SHOW", "TRAINER_UPDATE" }) do
        pcall(frame.RegisterEvent, frame, event)
    end
end

-- Beast Training -----------------------------------------------------------------
-- Forever opens Beast Training in the class trainer window, so the trainer
-- API lists the pet skills you can teach (seen in game 2026-11-13:
-- GetTrainerServiceInfo(i) -> "Bite", "unavailable", icon, 8, "Rank 2").
-- Each hunter has their own list, as they know different skills:
-- BeastScoutDB.trainers[ns.CharKey()].skills[ability][rank] = { state, level, cost }.
-- GetTrainerServiceCost(i) returns the training point cost (matched the
-- window for all 8 of River's entries in game). For a rank the pet out
-- already knows ("used") it returns 0, so those keep the cost seen before.
-- The cost is what that pet would pay: a rank refunds the one before it.
-- Its .pet is that pet's key (ns.PetKey), since the states and costs are only
-- true for it.
-- Until 0.14.18 the account shared one list, BeastScoutDB.trainer. Nothing says
-- whose it was, so it stands in until any hunter opens Beast Training again;
-- the others are then asked to open it once themselves.

local unclaimed -- a list read before the character's full name was known

-- The playing hunter's Beast Training list, or nil.
function ns.Trainer()
    local me = ns.CharKey()
    if me and unclaimed then
        if BeastScoutDB.trainer == unclaimed then ns.SaveTrainer(unclaimed) end
        unclaimed = nil
    end
    return me and BeastScoutDB.trainers and BeastScoutDB.trainers[me] or BeastScoutDB.trainer
end

function ns.SaveTrainer(list)
    local me = ns.CharKey()
    if not me then
        BeastScoutDB.trainer, unclaimed = list, list
        return
    end
    BeastScoutDB.trainers = BeastScoutDB.trainers or {}
    BeastScoutDB.trainers[me], BeastScoutDB.trainer = list, nil
end

function ns.ReadBeastTraining()
    if not (GetNumTrainerServices and GetTrainerServiceInfo) then return end
    if UnitExists("npc") then return end -- talking to a real class trainer
    local ok, n = pcall(GetNumTrainerServices)
    n = ok and tonumber(n) or 0
    if n == 0 then return end
    local skills = {}
    local before = ns.Trainer()
    before = before and before.skills or {}
    for i = 1, n do
        local info = { pcall(GetTrainerServiceInfo, i) }
        local name, state = info[2], info[3]
        if info[1] and type(name) == "string" and not IsSecret(name) then
            local rank, level = 1, nil
            for j = 4, #info do
                local v = info[j]
                -- "Rank 2", "Rang 2", "Rango 2": the number is the rank. Only
                -- text shaped like that, so an icon path's digits never count.
                local rankText = type(v) == "string" and not IsSecret(v) and not v:find("[\\/]")
                    and v:match("^%D*(%d+)%s*%)?$")
                if rankText then
                    rank = tonumber(rankText)
                elseif type(v) == "number" and not IsSecret(v) and j == 5 then
                    level = v
                end
            end
            if GetTrainerServiceLevelReq then
                local okLevel, req = pcall(GetTrainerServiceLevelReq, i)
                if okLevel and tonumber(req) then level = tonumber(req) end
            end
            local cost
            if GetTrainerServiceCost then
                local okCost, c = pcall(GetTrainerServiceCost, i)
                if okCost and not IsSecret(c) then cost = tonumber(c) end
            end
            name = ns.EnglishAbility(name) -- "Biss" -> "Bite"
            if state == "used" then
                -- Only a cost read while the rank wasn't known is real.
                local old = before[name] and before[name][rank]
                cost = old and old.state ~= "used" and old.cost or nil
            end
            skills[name] = skills[name] or {}
            skills[name][rank] = { state = state, level = level, cost = cost }
        end
    end
    local petName = UnitExists("pet") and UnitName("pet")
    ns.SaveTrainer({ skills = skills, at = time and time() or 0,
        pet = petName and not IsSecret(petName) and ns.OutPetKey() or nil })
    Debug("read Beast Training:", n, "entries")
end

-- Global functions and C_ namespace functions whose name contains any of
-- words (case-insensitive); a whole C_ namespace counts if its name does.
function ns.SearchClient(words)
    local function Matches(name)
        name = name:lower()
        for _, w in ipairs(words) do
            if name:find(w, 1, true) then return true end
        end
        return false
    end
    local hits, spaces = {}, {}
    for key, value in pairs(_G) do
        if type(key) == "string" then
            if type(value) == "function" and Matches(key) then
                hits[#hits + 1] = key
            elseif type(value) == "table" and key:find("^C_") then
                for fn, f in pairs(value) do
                    if type(f) == "function" and (Matches(key) or Matches(tostring(fn))) then
                        spaces[#spaces + 1] = key .. "." .. tostring(fn)
                    end
                end
            end
        end
    end
    table.sort(hits)
    table.sort(spaces)
    return hits, spaces
end

-- /beastscout probe [words]: find game functions by name, e.g. to learn how
-- Forever tells which food a pet eats. Default words: food, diet, edible, feed, eat.
function ns.ProbeNames(text)
    local words = {}
    for w in (text or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then words = { "food", "diet", "edible", "feed", "eat" } end
    local hits, spaces = ns.SearchClient(words)
    print("|cffabd473BeastScout|r probe for " .. table.concat(words, ", ") .. ":")
    print("  functions: " .. (#hits > 0 and table.concat(hits, ", ") or "none"))
    print("  in C_ namespaces: " .. (#spaces > 0 and table.concat(spaces, ", ") or "none"))
end

-- /beastscout trainer: what BeastScout can read from the Beast Training window.
-- Run it with the window open; the answer decides how to read it for real.
function ns.ProbeTrainer()
    local function Show(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        return table.concat(parts, " | ")
    end
    local apis = {}
    for _, name in ipairs({ "GetNumCrafts", "GetCraftInfo", "GetCraftDisplaySkillLine", "GetNumTrainerServices",
        "GetTrainerServiceInfo", "GetTrainerServiceCost" }) do
        if type(_G[name]) == "function" then apis[#apis + 1] = name end
    end
    print("|cffabd473BeastScout|r trainer probe. Functions: " .. (#apis > 0 and table.concat(apis, ", ") or "none"))
    for _, space in ipairs({ "C_PetTraining", "C_Trainer", "C_Craft", "C_ClassTrainer" }) do
        local t = _G[space]
        if type(t) == "table" then
            local names = {}
            for k in pairs(t) do names[#names + 1] = k end
            table.sort(names)
            print("  " .. space .. ": " .. table.concat(names, ", "))
        end
    end
    local shown = {}
    for _, name in ipairs({ "CraftFrame", "ClassTrainerFrame", "PetTrainingFrame", "BeastTrainingFrame" }) do
        local f = _G[name]
        if type(f) == "table" and f.IsShown and f:IsShown() then shown[#shown + 1] = name end
    end
    print("  open windows: " .. (#shown > 0 and table.concat(shown, ", ") or "none of the usual ones"))
    if GetNumCrafts then
        local ok, n = pcall(GetNumCrafts)
        local line = GetCraftDisplaySkillLine and select(2, pcall(GetCraftDisplaySkillLine))
        print("  crafts: " .. tostring(ok and n) .. ", skill line: " .. tostring(line))
        for i = 1, math.min(tonumber(ok and n) or 0, 12) do
            print("  " .. i .. ": " .. Show(select(2, pcall(GetCraftInfo, i))))
        end
    end
    if GetNumTrainerServices then
        local ok, n = pcall(GetNumTrainerServices)
        print("  trainer services: " .. tostring(ok and n))
        for i = 1, math.min(tonumber(ok and n) or 0, 12) do
            print("  " .. i .. ": " .. Show(select(2, pcall(GetTrainerServiceInfo, i)))
                .. "  cost: " .. (GetTrainerServiceCost and Show(select(2, pcall(GetTrainerServiceCost, i))) or "?"))
        end
    end

    -- Forever's Beast Training is its own window, so search for it by name.
    local hits, spaces = ns.SearchClient({ "train", "beast" })
    print("  functions named train/beast: " .. (#hits > 0 and table.concat(hits, ", ") or "none"))
    print("  in C_ namespaces: " .. (#spaces > 0 and table.concat(spaces, ", ") or "none"))

    -- Find the window by its text: any visible frame with a "Training Points"
    -- label (the Beast Training window's footer), named or not.
    local found = {}
    if EnumerateFrames then
        local f = EnumerateFrames()
        while f do
            local okShown, isShown = pcall(f.IsShown, f)
            if okShown and isShown and f.GetRegions then
                for _, region in ipairs({ f:GetRegions() }) do
                    local okText, text = pcall(function()
                        return region:GetObjectType() == "FontString" and region:GetText()
                    end)
                    if okText and type(text) == "string" and not IsSecret(text) and text:find("Training Points") then
                        local okName, name = pcall(function() return f.GetDebugName and f:GetDebugName() or f:GetName() end)
                        found[#found + 1] = tostring(okName and name or "?") .. " (\"" .. text .. "\")"
                    end
                end
            end
            f = EnumerateFrames(f)
            if #found >= 5 then break end
        end
    end
    print("  frames showing \"Training Points\": " .. (#found > 0 and table.concat(found, ", ") or "none"))
    pcall(ns.ReadBeastTraining)
    local n = 0
    local trainer = ns.Trainer()
    for _ in pairs(trainer and trainer.skills or {}) do n = n + 1 end
    print("  BeastScout has recorded " .. n .. " trainable skills.")
end

function ns.OnCollectEvent(event, ...)
    if event == "NAME_PLATE_UNIT_ADDED" then
        pcall(ns.OnNameplate, ...)
    elseif event == "PLAYER_TARGET_CHANGED" then
        ns.Observe("target")
        lastWild = Snapshot("target") or lastWild
    elseif event == "UNIT_SPELLCAST_SENT" then
        OnTameSpell(event, select(4, ...)) -- unit, target, castGUID, spellID
    elseif event:find("^UNIT_SPELLCAST_") then
        OnTameSpell(event, select(3, ...)) -- unit, castGUID, spellID
    elseif event == "UNIT_PET" then
        ScheduleTameCapture()
        C_Timer.After(1.5, function()
            pcall(ns.MeasurePet)
            pcall(ns.RememberPet)
            pcall(ns.LearnBagFood)
            pcall(ns.SyncStable)
        end)
    elseif event == "BAG_UPDATE_DELAYED" then
        pcall(ns.LearnBagFood)
    elseif event == "PET_BAR_UPDATE" or event == "SPELLS_CHANGED" or event == "UNIT_NAME_UPDATE" then
        ns.RecheckPet(1)
    elseif event == "PET_STABLE_SHOW" or event == "PET_STABLE_UPDATE" then
        ns.OnStableWindow(true)
        -- The list fills a moment after the window opens.
        C_Timer.After(0.5, function() pcall(ns.SyncStable) end)
    elseif event == "PET_STABLE_CLOSED" then
        ns.OnStableWindow(false)
    elseif event == "MERCHANT_SHOW" then
        -- The list fills a moment after the window opens.
        C_Timer.After(0.3, function() pcall(ns.ReadMerchant) end)
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        C_Timer.After(2, function() pcall(ns.AnnounceZoneUpgrades) end)
        C_Timer.After(5, function() pcall(ns.RetryShareChannel) end)
    elseif event == "PLAYER_REGEN_ENABLED" or event == "UNIT_LEVEL" then
        pcall(ns.MeasurePet)
        pcall(ns.RememberPet)
        -- Arrived mid-fight: the zone list waited for it to end.
        if event == "PLAYER_REGEN_ENABLED" then pcall(ns.AnnounceZoneUpgrades) end
    elseif event:find("CRAFT") or event:find("TRAINER") then
        Debug("training window event:", event)
        if event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
            -- The list fills a moment after the window opens; training a
            -- skill also updates the pet we remember.
            C_Timer.After(0.2, function()
                pcall(ns.ReadBeastTraining)
                pcall(ns.RememberPet)
            end)
        end
    end
end

-- Export ------------------------------------------------------------------------
-- Same line format as Community.lua, so tools/build_bestiary.py can merge
-- exports saved in contributions/ straight in.

local function LuaString(s)
    return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

function ns.ExportLines()
    local ids = {}
    for npcId, r in pairs(BeastScoutDB.npcs) do
        local speed = (r.speedSource == "tame" or r.speedSource == "pet") and r.speed
        if r.name and r.family and (speed or r.teaches) then table.insert(ids, npcId) end
    end
    table.sort(ids)

    local lines = {}
    for _, npcId in ipairs(ids) do
        local r = BeastScoutDB.npcs[npcId]
        local parts = { "name=" .. LuaString(r.name), "family=" .. LuaString(r.family) }
        if r.levelMin then table.insert(parts, "levelMin=" .. r.levelMin) end
        if r.levelMax then table.insert(parts, "levelMax=" .. r.levelMax) end
        if r.speed and (r.speedSource == "tame" or r.speedSource == "pet") then
            table.insert(parts, "speed=" .. r.speed)
            table.insert(parts, 'speedSource="tame"')
        end
        if r.teaches then
            local t = {}
            for _, a in ipairs(r.teaches) do table.insert(t, "{" .. LuaString(a[1]) .. ", " .. a[2] .. "}") end
            table.insert(parts, "teaches={ " .. table.concat(t, ", ") .. " }")
            table.insert(parts, 'teachesSource="' .. (r.teachesSource or "lore") .. '"')
        end
        if r.rare then table.insert(parts, "rare=true") end
        if r.spots and #r.spots > 0 then
            local sp = {}
            for _, s in ipairs(r.spots) do
                table.insert(sp, "{" .. LuaString(s[1]) .. ", " .. s[2] .. ", " .. s[3] .. "}")
            end
            table.insert(parts, "spots={ " .. table.concat(sp, ", ") .. " }")
        end
        if r.zones and #r.zones > 0 then
            local z = {}
            for _, zone in ipairs(r.zones) do table.insert(z, LuaString(zone)) end
            table.insert(parts, "zones={ " .. table.concat(z, ", ") .. " }")
        end
        table.insert(lines, "    [" .. npcId .. "] = { " .. table.concat(parts, ", ") .. " },")
    end
    return lines
end
