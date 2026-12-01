local _, ns = ...

-- Food on item tooltips: will your summoned pet eat this? Forever's client
-- has its own check, the same one Feed Pet uses. Confirmed in game
-- 2026-11-14: C_PetInfo.CanPetEatItem(itemID) -> true/false (an item link is
-- rejected), and C_PetInfo.GetPetFoodTypes() -> { "Meat", "Fish" }.

local unpack = unpack or table.unpack
local GREEN = "|cff40ff40"
local GREY = "|cff9d9d9d"

local function Call(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

-- true, false, or nil when the client can't tell us.
function ns.PetCanEat(itemID)
    if not itemID or not UnitExists("pet") or not C_PetInfo then return nil end
    local ok, answer = Call(C_PetInfo.CanPetEatItem, itemID)
    if ok and type(answer) == "boolean" and not ns.IsSecret(answer) then return answer end
    return nil
end

-- The summoned pet's food types as the client names them, e.g. { "Meat", "Fish" }.
function ns.PetFoodTypes()
    if not UnitExists("pet") then return {} end
    local fn = (C_PetInfo and C_PetInfo.GetPetFoodTypes) or GetPetFoodTypes
    local results = { Call(fn) }
    if not results[1] then return {} end
    local list = type(results[2]) == "table" and results[2] or { unpack(results, 2) }
    local names = {}
    for _, v in pairs(list) do
        if type(v) == "string" and not ns.IsSecret(v) then names[#names + 1] = v end
    end
    table.sort(names)
    return names
end

-- Food and drink only, so we don't say "won't eat" on every sword.
local function IsConsumable(itemID)
    local info = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not info or not itemID then return false end
    local ok, _, _, _, _, _, classID = Call(info, itemID)
    return ok and classID == 0
end

local function ItemOf(tooltip, data)
    local itemID = data and type(data.id) == "number" and data.id or nil
    local link
    if tooltip.GetItem then
        local ok, _, l, id = Call(tooltip.GetItem, tooltip)
        if ok then link, itemID = l, itemID or id end
    end
    if not itemID and type(link) == "string" then itemID = tonumber(link:match("item:(%d+)")) end
    return itemID, link
end

function ns.AddFoodLine(tooltip, data)
    if tooltip ~= GameTooltip or not UnitExists("pet") or not ns.TooltipShows("itemFood") then return end
    local itemID = ItemOf(tooltip, data)
    local eats = ns.PetCanEat(itemID)
    local name = UnitName("pet")
    if ns.IsSecret(name) or type(name) ~= "string" then name = "Your pet" end
    if eats then
        tooltip:AddLine(GREEN .. name .. " will eat this|r")
    elseif eats == false and IsConsumable(itemID) then
        tooltip:AddLine(GREY .. name .. " won't eat this|r")
    else
        return
    end
    tooltip:Show()
end

function ns.HookFoodTooltip()
    if TooltipDataProcessor and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.AddFoodLine)
    elseif GameTooltip.HookScript then
        pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetItem", function(tooltip) ns.AddFoodLine(tooltip) end)
    end
end

-- Diet food in your bags -------------------------------------------------------
-- The client can't say what kind of food an item is (Meat, Fish...), only
-- whether the pet you have out eats it. So BeastScout learns it from your
-- pets: each food in your bags remembers the diets of pets that ate it (its
-- kind is in every one) and of pets that wouldn't (it's in none).
-- BeastScoutDB.foodKinds[itemID] = { yes = { Meat=true, Fish=true }, no = { Bread=true } }.
-- Only food some pet has eaten counts, so water never passes for food.
-- Other players' pets teach it too: what BeastScout players learned is
-- bundled (ns.FOOD_KINDS, FoodKinds.lua) and shared in game (Share.lua,
-- BeastScoutDB.guildFood[itemID][player], used once two players agree).

-- The kinds of food, as the English client names them. Only these are shared.
ns.FOOD_KIND_NAMES = { "Meat", "Fish", "Cheese", "Bread", "Fungus", "Fruit", "Raw Meat", "Raw Fish" }

local function BagItems()
    local c = C_Container or {}
    local slots = c.GetContainerNumSlots or GetContainerNumSlots
    local itemAt = c.GetContainerItemID or GetContainerItemID
    local ids, seen = {}, {}
    if not slots or not itemAt then return ids end
    for bag = 0, 4 do
        local ok, n = Call(slots, bag)
        if ok and type(n) == "number" and not ns.IsSecret(n) then
            for slot = 1, n do
                local okID, id = Call(itemAt, bag, slot)
                if okID and type(id) == "number" and not ns.IsSecret(id) and not seen[id] and IsConsumable(id) then
                    seen[id] = true
                    ids[#ids + 1] = id
                end
            end
        end
    end
    return ids
end

local function SetOf(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

-- The kinds an item can still be, or nil until some pet has eaten it.
local function KindsOf(rec)
    if not rec or not rec.yes then return nil end
    local out = {}
    for k in pairs(rec.yes) do
        if not (rec.no and rec.no[k]) then out[k] = true end
    end
    return out
end

-- Everything known about an item, merged: its kind is in every diet that
-- ate it and in none that didn't.
local function Merge(recs)
    local yes, no = nil, {}
    for _, r in ipairs(recs) do
        if r.yes then
            if not yes then
                yes = {}
                for k in pairs(r.yes) do yes[k] = true end
            else
                for k in pairs(yes) do
                    if not r.yes[k] then yes[k] = nil end
                end
            end
        end
        for k in pairs(r.no or {}) do no[k] = true end
    end
    return KindsOf({ yes = yes, no = no })
end

local function Count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

-- The kinds an item can be, from your pets, the bundled player data and (once
-- two players agree) in-game shares; nil if no pet anyone knows of ate it.
-- When they disagree, your own pets win, then the bundled data.
function ns.FoodKindsFor(id)
    local own = BeastScoutDB.foodKinds and BeastScoutDB.foodKinds[id]
    local bundled = ns.FOOD_KINDS and ns.FOOD_KINDS[id]
    local heard = BeastScoutDB.guildFood and BeastScoutDB.guildFood[id]
    local recs = {}
    if own then recs[#recs + 1] = own end
    if bundled then recs[#recs + 1] = { yes = SetOf(bundled) } end
    if Count(heard) >= 2 then
        for _, r in pairs(heard) do recs[#recs + 1] = r end
    end
    local kinds = Merge(recs)
    if kinds and next(kinds) then return kinds end
    kinds = KindsOf(own)
    if kinds and next(kinds) then return kinds end
    return bundled and SetOf(bundled) or nil
end

local function SameSet(a, b)
    for k in pairs(a or {}) do if not (b and b[k]) then return false end end
    for k in pairs(b or {}) do if not (a and a[k]) then return false end end
    return true
end

-- With a pet out: what each food in your bags tells us about its kind.
function ns.LearnBagFood()
    if not UnitExists("pet") then return end
    local diet = ns.PetFoodTypes()
    if #diet == 0 then return end
    local dietSet = SetOf(diet)
    BeastScoutDB.foodKinds = BeastScoutDB.foodKinds or {}
    local db = BeastScoutDB.foodKinds
    for _, id in ipairs(BagItems()) do
        local eats = ns.PetCanEat(id)
        if eats == nil then return end -- the client can't tell right now
        local old = db[id]
        -- A copy, so it can be compared with what was saved before.
        local rec = { yes = old and old.yes }
        if old and old.no then
            rec.no = {}
            for k in pairs(old.no) do rec.no[k] = true end
        end
        if eats then
            local yes = {}
            for k in pairs(dietSet) do
                if not rec.yes or rec.yes[k] then yes[k] = true end
            end
            rec.yes = yes
        else
            rec.no = rec.no or {}
            for k in pairs(dietSet) do rec.no[k] = true end
        end
        local kinds = KindsOf(rec)
        if kinds and not next(kinds) then
            -- Answers that don't fit together (a patch changed the item?): start over from this one.
            rec = eats and { yes = dietSet } or { no = dietSet }
        end
        db[id] = rec
        if ns.QueueFoodShare and not (old and SameSet(old.yes, rec.yes) and SameSet(old.no, rec.no)) then
            ns.QueueFoodShare(id)
        end
    end
end

local function ItemName(id)
    local name = (C_Item and C_Item.GetItemNameByID and select(2, Call(C_Item.GetItemNameByID, id)))
    if type(name) ~= "string" and GetItemInfo then name = select(2, Call(GetItemInfo, id)) end
    if type(name) ~= "string" or ns.IsSecret(name) then return nil end
    return name
end

-- Food in your bags a beast of this family eats. Returns the diet kinds you
-- have food for ({ Meat = true }) and the food's names, sorted. A summoned pet
-- of the same family answers exactly; otherwise what your pets taught us.
function ns.DietFood(family, diet)
    local dietSet = SetOf(diet)
    local have, names = {}, {}
    local petFamily = UnitExists("pet") and ns.FamilyOf("pet") or nil
    for _, id in ipairs(BagItems()) do
        local kinds, sure = ns.FoodKindsFor(id), false
        if kinds and next(kinds) then
            sure = true
            local count, only = 0, nil
            for k in pairs(kinds) do
                count, only = count + 1, k
                if not dietSet[k] then sure = false end
            end
            if count == 1 and dietSet[only] then have[only] = true end
        end
        if petFamily == family then
            local eats = ns.PetCanEat(id)
            if eats ~= nil then sure = eats end
        end
        if sure then names[#names + 1] = ItemName(id) or ("item " .. id) end
    end
    table.sort(names)
    return have, names
end

-- Food vendors ----------------------------------------------------------------
-- Opening a vendor's window remembers the food and drink it sells, and where
-- you stood: BeastScoutDB.vendors[npcId] = { name, spot = { zone, x, y },
-- items = { { itemID, name } } }. find food then asks the client which of
-- those your summoned pet eats (CanPetEatItem works on any item ID, not just
-- ones in your bags), so one visit covers every pet you'll ever have.

local function MerchantItem(i)
    local id = GetMerchantItemID and GetMerchantItemID(i)
    local name
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
        if ok and type(info) == "table" then name = info.name end
    end
    if not name and GetMerchantItemInfo then name = GetMerchantItemInfo(i) end
    if not id and GetMerchantItemLink then
        local link = GetMerchantItemLink(i)
        id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
    end
    if ns.IsSecret(id) or ns.IsSecret(name) then return nil end
    return id, name
end

function ns.ReadMerchant()
    local npcId = ns.NpcIdFromGUID(UnitGUID("npc"))
    local count = GetMerchantNumItems and GetMerchantNumItems() or 0
    if not npcId or ns.IsSecret(count) or count == 0 then return end
    local items = {}
    for i = 1, count do
        local id, name = MerchantItem(i)
        if id and IsConsumable(id) then items[#items + 1] = { id, name } end
    end
    BeastScoutDB.vendors = BeastScoutDB.vendors or {}
    if #items == 0 then
        BeastScoutDB.vendors[npcId] = nil -- sells no food (any more)
        return
    end
    local old = BeastScoutDB.vendors[npcId]
    local vendorName = UnitName("npc")
    BeastScoutDB.vendors[npcId] = {
        name = (not ns.IsSecret(vendorName) and vendorName) or (old and old.name) or "?",
        spot = ns.CurrentSpot and ns.CurrentSpot() or (old and old.spot),
        items = items,
    }
end

-- Your pet's food from one vendor: { "Tough Jerky", ... }, or {} (nil when
-- the client can't tell).
function ns.VendorFoodForPet(vendor)
    local out = {}
    for _, item in ipairs(vendor.items or {}) do
        local eats = ns.PetCanEat(item[1])
        if eats == nil then return nil end
        if eats then out[#out + 1] = item[2] or ("item " .. item[1]) end
    end
    return out
end

-- /beastscout food [itemID]: raw answers from the client, for troubleshooting. Without an ID it uses the item under the mouse.
function ns.ProbeFood(arg)
    local say = function(text) print("|cffabd473BeastScout|r food probe: " .. text) end
    if not UnitExists("pet") then say("summon your pet first.") return end
    local raw = { Call((C_PetInfo and C_PetInfo.GetPetFoodTypes) or GetPetFoodTypes) }
    local shown = {}
    for i = 2, #raw do
        local v = raw[i]
        if type(v) == "table" then
            local parts = {}
            for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(x) end
            shown[#shown + 1] = "{" .. table.concat(parts, ", ") .. "}"
        else
            shown[#shown + 1] = tostring(v)
        end
    end
    say("GetPetFoodTypes " .. (raw[1] and ("-> " .. (#shown > 0 and table.concat(shown, ", ") or "(nothing)")) or "failed"))

    local itemID, link = tonumber(arg or "")
    if not itemID and GameTooltip:IsShown() then itemID, link = ItemOf(GameTooltip) end
    if not itemID then
        say("hover an item and type /beastscout food again, or /beastscout food <itemID>.")
        return
    end
    local r = { pcall(C_PetInfo and C_PetInfo.CanPetEatItem or error, itemID) }
    local out = {}
    for i = 2, #r do out[#out + 1] = tostring(r[i]) end
    say("CanPetEatItem(" .. itemID .. ")" .. (link and (" " .. link) or "") .. (r[1] and " -> " or " error: ")
        .. table.concat(out, ", "))
end
