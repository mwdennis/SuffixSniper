-- Adds Suffix Sniper's price advice to the tooltip of any suffixed green (or blue, if
-- enabled): what to list it at, what it's worth and where that comes from, what's listed
-- now, and what you paid if you bought it with Suffix Sniper.
local _, ns = ...
local Logic = ns.Logic

local CACHE_SECONDS = 30
local cache = {} -- full item name -> { time, value, source, sources }

local function Ago(t)
  local minutes = math.floor((GetServerTime() - t) / 60)
  if minutes < 60 then return minutes .. " min ago" end
  local hours = math.floor(minutes / 60)
  if hours < 48 then return hours .. " h ago" end
  return math.floor(hours / 24) .. " days ago"
end

local function LastPurchase(name)
  local purchases = ns.db.purchases
  for i = #purchases, 1, -1 do
    local p = purchases[i]
    if (p.name or Logic.NameFromLink(p.link)) == name then return p end
  end
  return nil
end

local function ValueFor(itemID, suffix, name)
  local c = cache[name]
  if c and GetTime() - c.time < CACHE_SECONDS then return c end
  local value, source, sources = ns.Pricing.Value(itemID, suffix, name)
  c = { time = GetTime(), value = value, source = source, sources = sources }
  cache[name] = c
  return c
end

local SOURCE = { history = "own scans", auctionator = "Auctionator history", model = "TSM model",
  blend = "Auctionator/TSM blend", sales = "your sales", uncertain = "TSM model; history looks unreliable" }

--- Listing advice for a suffixed green (or blue, if enabled), or nil for anything else.
--- lowestOther: the cheapest competing listing if known right now (else the last scan's).
--- Returns { name, itemID, suffix, value, source, sources, market, resale }.
function ns.Advice(link, lowestOther)
  if not ns.db or type(link) ~= "string" then return nil end
  local itemID = Logic.ItemIDFromLink(link)
  local name = Logic.NameFromLink(link)
  if not itemID or not name then return nil end
  local quality = select(3, C_Item.GetItemInfo(link))
  if not ns.settings.qualities[quality] then return nil end
  local suffix = Logic.ParseSuffix(name, C_Item.GetItemNameByID(itemID))
  if not suffix then return nil end
  local v = ValueFor(itemID, suffix, name)
  local market = ns.db.market[name]
  local lowest = lowestOther
  if lowest == nil then lowest = market and market.lowest end
  return {
    name = name, itemID = itemID, suffix = suffix,
    value = v.value, source = v.source, sources = v.sources, market = market,
    resale = Logic.ResalePrice(v.value, lowest, ns.settings.undercut),
  }
end

local function AddAdvice(tooltip, link)
  if not ns.db or not ns.settings.tooltip or type(link) ~= "string" then return end
  local owner = tooltip:GetOwner()
  if owner and owner.deal then return end -- a deal row: its own tooltip has the details
  local advice = ns.Advice(link)
  if not advice then return end
  local name, v, market = advice.name, advice, advice.market
  local purchase = LastPurchase(name)
  if not v.value and not market and not purchase then return end

  local resale = advice.resale
  tooltip:AddLine(" ")
  if resale then
    tooltip:AddDoubleLine("|cff33ff99Suffix Sniper:|r list at", ns.Money(resale), 1, 1, 1, 1, 1, 1)
  else
    tooltip:AddLine("|cff33ff99Suffix Sniper|r")
  end
  local function Line(left, right) tooltip:AddDoubleLine(left, right, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8) end
  -- When others are listed well under the value, undercutting them sells fastest, but
  -- holding out may get more.
  if resale and v.value and resale < v.value * 0.85 then
    tooltip:AddDoubleLine("  Worth, if you can wait", ns.Money(v.value), 0.8, 0.8, 0.8, 1, 0.82, 0)
  end
  if v.value then
    Line("  Value (" .. (SOURCE[v.source] or v.source or "?") .. ")", ns.Money(v.value))
    local src = v.sources or {}
    if src.sales then Line("    Your sales (" .. src.salesCount .. ")", ns.Money(src.sales)) end
    if src.history then Line("    Own scans (" .. src.historyDays .. " days)", ns.Money(src.history)) end
    if src.auctionator then Line("    Auctionator history (" .. src.auctionatorDays .. " days)", ns.Money(src.auctionator)) end
    if src.model then
      Line(("    TSM model: %s x%.1f (%s)"):format(ns.Money(src.tsmBase), src.premium, src.premiumKind or "learned"),
        ns.Money(src.model))
    end
  end
  if market then
    local listed
    if market.lowest then
      listed = ("%s, %d listed (%s)"):format(ns.Money(market.lowest), market.count or 0, Ago(market.time))
    else
      listed = "none others (" .. Ago(market.time) .. ")"
    end
    tooltip:AddDoubleLine("  Lowest listed", listed, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
  end
  if purchase then
    tooltip:AddDoubleLine("  You bought one for", ("%s (%s)"):format(ns.Money(purchase.price), date("%b %d", purchase.time)),
      0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
    if resale and purchase.price then
      local profit = math.floor(resale * (1 - ns.settings.ahCut) - purchase.price)
      local r, g = profit >= 0 and 0.3 or 1, profit >= 0 and 1 or 0.3
      tooltip:AddDoubleLine("  Profit if it sells at that price", ns.Money(profit), 0.8, 0.8, 0.8, r, g, 0.3)
    end
  end
  tooltip:Show()
end

-- Modern clients: one hook for every item tooltip. Older ones: the classic script hook.
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    local ok, _, link = pcall(tooltip.GetItem, tooltip)
    if ok then pcall(AddAdvice, tooltip, link) end
  end)
else
  for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
    tt:HookScript("OnTooltipSetItem", function(tooltip)
      local _, link = tooltip:GetItem()
      pcall(AddAdvice, tooltip, link)
    end)
  end
end
