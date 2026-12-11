-- Where prices come from: TradeSkillMaster, Auctionator's per-suffix price history, and
-- Suffix Sniper's own per-suffix history.
local _, ns = ...
local Logic = ns.Logic

local Pricing = {}
ns.Pricing = Pricing

function Pricing.HasTSM()
  return type(TSM_API) == "table" and type(TSM_API.GetCustomPriceValue) == "function"
end

function Pricing.HasAuctionator()
  return type(Auctionator) == "table" and type(Auctionator.API) == "table"
    and type(Auctionator.API.v1) == "table"
end

--[[ TradeSkillMaster. Its Forever data (from the TSM desktop app) is per plain item only:
     every suffix of a green shares one realm market value, one region sale price and one
     sale rate. So TSM gives the item's price level and how well it sells, and the suffix
     premium (learned from Auctionator, below) scales it to the specific suffix. ]]

--- Any TSM custom price string for an item string, or nil.
function Pricing.TSMPrice(priceString, itemString)
  if not Pricing.HasTSM() then return nil end
  local ok, value = pcall(TSM_API.GetCustomPriceValue, priceString, itemString)
  if ok and type(value) == "number" then return value end
  return nil
end

--- What the plain item sells for (default: region sale average).
function Pricing.TSMBase(itemID)
  local v = Pricing.TSMPrice(ns.settings.tsmBaseSource, "i:" .. itemID)
  return v and v > 0 and v or nil
end

--- How well the plain item sells across the region: sale rate (0-1) and sold per day.
--- TSM rounds custom prices to whole numbers, hence the scaling.
function Pricing.SaleStats(itemID)
  local itemString = "i:" .. itemID
  local rate = Pricing.TSMPrice("DBRegionSaleRate*10000", itemString)
  local perDay = Pricing.TSMPrice("DBRegionSoldPerDay*1000", itemString)
  return rate and rate / 10000, perDay and perDay / 1000
end

--- The deposit for one listing at your usual duration (Forever's faction AH rates), used
--- to cost the listings of slow sellers expected to expire.
function Pricing.Deposit(itemID)
  local vendor = C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(itemID))
  return Logic.Deposit(vendor, ns.settings.listHours)
end

--[[ Auctionator's price history. On Forever, Auctionator records every scan per item AND
     suffix, under the key "gr:<itemID>:<suffix number>", keeping each day's lowest and
     highest lowest-price. We use the median of the daily highest lowest-price over recent
     days, leaving out today so the cheap listing being judged can't lower its own value. ]]

local function AuctionatorDB()
  if type(Auctionator) ~= "table" or type(Auctionator.Database) ~= "table" then return nil end
  if type(Auctionator.Database.GetPriceHistory) ~= "function" then return nil end
  return Auctionator.Database
end

--- Auctionator's database key for one item + suffix, or nil if it can't be worked out.
function Pricing.AuctionatorKey(itemID, suffix)
  local U = type(Auctionator) == "table" and Auctionator.Utilities
  if type(U) ~= "table" then return nil end
  local index = U.SuffixesToLabel and U.SuffixesToLabel[suffix]
  if index then return "gr:" .. itemID .. ":" .. index end
  -- Suffix names used twice (e.g. two "of Intellect" versions) are told apart by bonus ID.
  if type(U.SuffixesExtraChecks) == "table" and type(U.SuffixBonusIDs) == "table" then
    local base = C_Item.GetItemNameByID(itemID)
    if not base then return nil end
    for _, bonusID in ipairs(U.SuffixesExtraChecks) do
      local name = C_Item.GetItemNameByID("item:" .. itemID .. string.rep(":", 12) .. "1:" .. bonusID)
      if name == base .. " " .. suffix then return "gr:" .. itemID .. ":" .. U.SuffixBonusIDs[bonusID] end
    end
  end
  return nil
end

local function AuctionatorToday()
  local day0 = type(Auctionator) == "table" and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
  if not day0 then return nil end
  return math.floor((time() - day0) / 86400)
end

--- Median daily price for an Auctionator key over recent days (not today).
--- Returns value, days; value is nil with fewer than minDays days.
function Pricing.AuctionatorHistoryByKey(dbKey, minDays)
  local db = AuctionatorDB()
  if not db or not dbKey then return nil, 0 end
  local ok, history = pcall(db.GetPriceHistory, db, dbKey)
  if not ok or type(history) ~= "table" then return nil, 0 end
  local today = AuctionatorToday()
  local values = {}
  for _, entry in ipairs(history) do -- newest first
    if #values >= ns.settings.historyDays then break end
    -- The day's lowest listing price (see EntryValue).
    local price = entry.minSeen or entry.maxSeen
    if tonumber(entry.rawDay) ~= today and price then
      values[#values + 1] = price
    end
  end
  if #values < (minDays or 1) then return nil, #values end
  return Logic.Median(values), #values
end

function Pricing.AuctionatorHistory(itemID, suffix)
  return Pricing.AuctionatorHistoryByKey(Pricing.AuctionatorKey(itemID, suffix), ns.settings.minHistoryDays)
end

--[[ Suffix premiums, learned across every item in Auctionator's history: how much each
     suffix sells for compared with the typical (median) suffix of the same item, by
     item-level band. Rebuilt once a day; the walk is spread over several frames. ]]

Pricing.premiums = nil
local building = false

local function ItemLevelBand(itemID)
  local level
  if C_Item.GetDetailedItemLevelInfo then level = C_Item.GetDetailedItemLevelInfo(itemID) end
  if not level and C_Item.GetItemInfo then level = select(4, C_Item.GetItemInfo(itemID)) end
  return Logic.LevelBand(level)
end

--- Median of an Auctionator entry's daily prices over recent days, not counting today.
--- Each day counts its lowest listing price (l, kept when it differs from h; else h), so a
--- seller relisting high day after day sways it less. Returns value, days.
local function EntryValue(entry, today, minDays)
  if type(entry) ~= "table" or type(entry.h) ~= "table" then return nil end
  local lows = type(entry.l) == "table" and entry.l or {}
  local days = {}
  for day in pairs(entry.h) do
    local d = tonumber(day)
    if d and d ~= today then days[#days + 1] = d end
  end
  if #days < minDays then return nil end
  table.sort(days, function(a, b) return a > b end)
  local values = {}
  for i = 1, math.min(#days, ns.settings.historyDays) do
    local key = tostring(days[i])
    values[i] = lows[key] or lows[days[i]] or entry.h[key] or entry.h[days[i]]
  end
  return Logic.Median(values), #values
end

--- An item's quality (2 green, 3 blue); green when the game hasn't loaded it yet (asked
--- for, so the next rebuild knows).
local function Quality(itemID)
  local q = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
  if not q and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
  return q or 2
end
Pricing.Quality = Quality

function Pricing.RebuildPremiums()
  local db = AuctionatorDB()
  local labels = type(Auctionator) == "table" and Auctionator.Utilities and Auctionator.Utilities.SuffixLabels
  if building or not db or type(db.db) ~= "table" or type(labels) ~= "table" then return false end
  building = true
  local today = AuctionatorToday()
  local keys = {}
  for key in pairs(db.db) do
    if type(key) == "string" and key:sub(1, 3) == "gr:" then keys[#keys + 1] = key end
  end
  local items, i = {}, 1
  local function Step()
    local last = math.min(i + 400, #keys)
    for index = i, last do
      local itemID, suffixIndex = keys[index]:match("^gr:(%d+):(%d+)$")
      local suffix = suffixIndex and labels[tonumber(suffixIndex)]
      if suffix then
        local value = EntryValue(db.db[keys[index]], today, 2)
        if value and value > 0 then
          itemID = tonumber(itemID)
          local item = items[itemID]
          if not item then
            item = { band = ItemLevelBand(itemID), suffixes = {}, quality = Quality(itemID) }
            items[itemID] = item
          end
          item.suffixes[suffix] = value
        end
      end
    end
    i = last + 1
    if i <= #keys then
      C_Timer.After(0, Step)
    else
      Pricing.premiums = Logic.SuffixPremiums(items, 3, ns.settings.minPremiumSamples)
      -- And per quality, so a blue with little history leans on other blues, not greens.
      local byQuality = {}
      for itemID, item in pairs(items) do
        byQuality[item.quality] = byQuality[item.quality] or {}
        byQuality[item.quality][itemID] = item
      end
      Pricing.premiumsByQuality = {}
      for quality, group in pairs(byQuality) do
        Pricing.premiumsByQuality[quality] = Logic.SuffixPremiums(group, 3, ns.settings.minPremiumSamples)
      end
      Pricing.premiumsDay = today
      building = false
      if ns.UI then ns.UI.Refresh() end
    end
  end
  Step()
  return true
end

--- Rebuild if missing or from an earlier day.
function Pricing.EnsurePremiums()
  if not Pricing.premiums or Pricing.premiumsDay ~= AuctionatorToday() then
    Pricing.RebuildPremiums()
  end
end

ns.On("PLAYER_LOGIN", function()
  C_Timer.After(5, function() pcall(Pricing.RebuildPremiums) end)
end)

--- This item's own suffix prices from Auctionator's history (cached per session for a
--- few minutes), for the item-specific premium.
local itemPrices = {}
local function ItemSuffixPrices(itemID)
  local cached = itemPrices[itemID]
  if cached and GetTime() - cached.time < 300 then return cached.prices, cached.days end
  local db = AuctionatorDB()
  local labels = type(Auctionator) == "table" and Auctionator.Utilities and Auctionator.Utilities.SuffixLabels
  if not db or type(db.db) ~= "table" or type(labels) ~= "table" then return nil end
  local today = AuctionatorToday()
  local prices, days = {}, {}
  for index, label in ipairs(labels) do
    local value, n = EntryValue(db.db["gr:" .. itemID .. ":" .. index], today, 2)
    if value and value > 0 then prices[label], days[label] = value, n end
  end
  itemPrices[itemID] = { time = GetTime(), prices = prices, days = days }
  return prices, days
end

--- Model value: TSM's sale price for the plain item x this suffix's premium. The premium
--- comes from this item's own suffix prices when Auctionator has them (3+ priced suffixes);
--- otherwise from what the suffix fetches across all items at this item level. (The
--- cross-item figure can be far off for a given item: at level 60, a few Shadow Wrath
--- listings asking 100-200g pushed it to ~39x, while on High Councillor's Gloves it's 8.4x.)
--- Returns value, tsmBase, premium, premiumKind ("this item" / "all items"); any may be nil.
function Pricing.Model(itemID, suffix)
  local base = Pricing.TSMBase(itemID)
  local prices, days = ItemSuffixPrices(itemID)
  local own = Logic.ItemPremium(prices, suffix, 3)
  -- The typical premium across all items and levels (per-level figures are easily skewed
  -- by a few high asks); the item's own premium counts for more the more days back it.
  -- Items of the same quality first (blues with blues); all items if too few of them.
  local quality = Quality(itemID)
  local group = quality == 2 and "greens" or quality == 3 and "blues" or "items"
  local cross = Logic.Premium(Pricing.premiumsByQuality and Pricing.premiumsByQuality[quality], suffix, nil)
  if not cross then
    cross, group = Logic.Premium(Pricing.premiums, suffix, nil), "items"
  end
  local premium = Logic.ShrinkPremium(own, days and days[suffix], cross, ns.settings.premiumPriorDays)
  local kind
  if own and cross then
    kind = ("this item x%.1f over %d days, all %s x%.1f"):format(own, days[suffix] or 0, group, cross)
  elseif own then
    kind = "this item"
  elseif cross then
    kind = "all " .. group
  end
  if base and premium then return math.floor(base * premium + 0.5), base, premium, kind end
  return nil, base, premium, kind
end

local function ItemHistory(itemID)
  local h = ns.db.history[itemID]
  if not h then
    h = {}
    ns.db.history[itemID] = h
  end
  return h
end

function Pricing.RecordScan(itemID, suffix, day, medianUnit)
  local h = ItemHistory(itemID)
  h[suffix] = h[suffix] or {}
  Logic.RecordDay(h[suffix], day, medianUnit)
end

function Pricing.Prune(today)
  local minDay = today - ns.settings.historyDays
  for itemID, suffixes in pairs(ns.db.history) do
    local any = false
    for suffix, days in pairs(suffixes) do
      Logic.Prune(days, minDay)
      if next(days) then any = true else suffixes[suffix] = nil end
    end
    if not any then ns.db.history[itemID] = nil end
  end
end

function Pricing.History(itemID, suffix)
  local h = ns.db.history[itemID]
  if not h then return nil, 0 end
  return Logic.MarketValue(h[suffix], ns.settings.minHistoryDays)
end

--- Median value of the item's suffixes that are not premium: what the item "normally" sells for.
--- Uses the user's premium list only (not the auto rule), to avoid a circular definition.
--- Falls back to Auctionator's plain item key, which holds the cheapest of all its
--- suffixes each day - in practice what the ordinary suffixes go for.
function Pricing.BasePrice(itemID)
  local h = ns.db.history[itemID]
  local values = {}
  for suffix, days in pairs(h or {}) do
    if not Logic.IsPremium(suffix, ns.settings.premiumSuffixes) then
      local v = Logic.MarketValue(days, 1)
      if v then values[#values + 1] = v end
    end
  end
  local own = Logic.Median(values)
  if own then return own end
  return (Pricing.AuctionatorHistoryByKey(tostring(itemID), 1))
end

--- All prices for one item + suffix, plus the one chosen by the current mode.
--- fullName ("Bandit's Cloak of the Monkey") finds our own sales of it.
function Pricing.Value(itemID, suffix, fullName)
  local s = ns.settings
  local history, historyDays = Pricing.History(itemID, suffix)
  local auctionator, auctionatorDays = Pricing.AuctionatorHistory(itemID, suffix)
  local sales, salesCount = nil, 0
  if ns.Sales then sales, salesCount = ns.Sales.Value(fullName) end
  local model, tsmBase, premium, premiumKind = Pricing.Model(itemID, suffix)
  local sources = {
    history = history, historyDays = historyDays,
    auctionator = auctionator, auctionatorDays = auctionatorDays,
    sales = sales, salesCount = salesCount,
    model = model, tsmBase = tsmBase, premium = premium, premiumKind = premiumKind,
  }
  local value, source = Logic.ChooseValue(sources, s.priceMode, s.blendDays, s.guardRatio)
  return value, source, sources
end
