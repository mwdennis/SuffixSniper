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

--- TSM value for the exact item variant (its item string keeps the suffix).
function Pricing.TSM(link)
  if not Pricing.HasTSM() or not link then return nil end
  local ok, itemString = pcall(TSM_API.ToItemString, link)
  if not ok or not itemString then return nil end
  local ok2, value = pcall(TSM_API.GetCustomPriceValue, ns.settings.tsmSource, itemString)
  if ok2 and type(value) == "number" and value > 0 then return value end
  return nil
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
    if tonumber(entry.rawDay) ~= today and entry.maxSeen then
      values[#values + 1] = entry.maxSeen
    end
  end
  if #values < (minDays or 1) then return nil, #values end
  return Logic.Median(values), #values
end

function Pricing.AuctionatorHistory(itemID, suffix)
  return Pricing.AuctionatorHistoryByKey(Pricing.AuctionatorKey(itemID, suffix), ns.settings.minHistoryDays)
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

--- All prices for one listing, plus the one chosen by the current mode.
function Pricing.Value(link, itemID, suffix)
  local sources = {
    history = (Pricing.History(itemID, suffix)),
    tsm = Pricing.TSM(link),
    auctionator = (Pricing.AuctionatorHistory(itemID, suffix)),
  }
  local value, source = Logic.ChooseValue(sources, ns.settings.priceMode)
  return value, source, sources
end
