-- Where prices come from: TradeSkillMaster, Auctionator, and Suffix Sniper's own per-suffix history.
local ADDON_NAME, ns = ...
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

--- Auctionator's latest full-scan price. It may not tell suffixes apart, so it is the
--- last resort in the default mode and mainly shown for reference.
function Pricing.Auctionator(link)
  if not Pricing.HasAuctionator() or not link then return nil end
  local fn = Auctionator.API.v1.GetAuctionPriceByItemLink
  if type(fn) ~= "function" then return nil end
  local ok, value = pcall(fn, ADDON_NAME, link)
  if ok and type(value) == "number" and value > 0 then return value end
  return nil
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
function Pricing.BasePrice(itemID)
  local h = ns.db.history[itemID]
  if not h then return nil end
  local values = {}
  for suffix, days in pairs(h) do
    if not Logic.IsPremium(suffix, ns.settings.premiumSuffixes) then
      local v = Logic.MarketValue(days, 1)
      if v then values[#values + 1] = v end
    end
  end
  return Logic.Median(values)
end

--- All prices for one listing, plus the one chosen by the current mode.
function Pricing.Value(link, itemID, suffix)
  local sources = {
    history = (Pricing.History(itemID, suffix)),
    tsm = Pricing.TSM(link),
    auctionator = Pricing.Auctionator(link),
  }
  local value, source = Logic.ChooseValue(sources, ns.settings.priceMode)
  return value, source, sources
end
