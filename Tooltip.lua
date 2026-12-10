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

-- Cut your losses? For a Suffix Sniper buy you still hold: relisting vs selling below
-- break-even vs vendoring / disenchanting, per copy (see Logic.CutLosses).
--- The cut-your-losses verdict for a held Suffix Sniper buy (see Logic.CutLosses): for the
--- tooltip and the bag icons. nil if it doesn't apply.
local function CutLossesVerdict(advice)
  local name, itemID = advice.name, advice.itemID
  if not ns.Ledger or not itemID or not advice.value then return end
  local cost, held = ns.Ledger.CostOf(name)
  if not cost then return end
  local rate = ns.Pricing.SaleStats(itemID)
  if not rate or rate <= 0 then return end
  local vendor = select(11, GetItemInfo(itemID)) or 0
  local de = ns.Pricing.TSMPrice("Destroy", "i:" .. itemID) or 0
  local liquidation = math.max(vendor, de)
  local how = de > vendor and "disenchant" or "vendor"
  local s = ns.settings

  -- What you'd list at now, as the Selling tab would (from the last look at listings).
  local market = advice.market
  local others = market and market.lowest and { market.lowest } or {}
  local src = advice.sources or {}
  local recent = src.auctionator or src.history
  local floor = Logic.BreakEven(cost, s.ahCut)
  local target = Logic.UndercutTarget(others, s.undercut, floor)
  local price = Logic.ListingPrice(advice.value, target, s.undercut, recent, s.markup)
  if not price then return end
  if floor and price < floor then price = floor end
  local unfloored = Logic.ListingPrice(advice.value, others[1], s.undercut, recent, s.markup)
  local ahead = (others[1] and others[1] < price) and 1 or 0 -- a cheaper listing sells first

  -- Expiries so far, shared over the copies you hold.
  local since
  for _, p in ipairs(ns.db.purchases or {}) do
    if (p.name or Logic.NameFromLink(p.link)) == name and (not since or p.time < since) then since = p.time end
  end
  -- Each counted in 8-hour listings: a 24-hour expiry says more than a 2-hour one.
  local expired, weight = 0, 0
  for _, l in ipairs(ns.db.lostDeposits or {}) do
    if l.name == name and (not since or l.time >= since) then
      expired = expired + 1
      weight = weight + (l.hours or 8) / 8
    end
  end
  local perCopy = weight / held

  local function For(position)
    return Logic.CutLosses({ price = price, market = unfloored, cut = s.ahCut, deposit = ns.Pricing.Deposit(itemID),
      liquidation = liquidation, rate = rate, trust = s.trust, expiries = perCopy, position = position + ahead,
      hours = s.listHours })
  end
  local first, last = For(1), For(held)
  if not first or not last then return end
  local cutCount = 0
  for i = 1, held do
    if For(i).best == "liquidate" then cutCount = cutCount + 1 end
  end
  return { first = first, last = last, cutCount = cutCount, held = held, how = how, liquidation = liquidation,
    price = price, unfloored = unfloored, cost = cost, expired = expired }
end


local function AddCutLosses(tooltip, advice)
  local v = CutLossesVerdict(advice)
  if not v then return end
  local first, last, cutCount, held, how = v.first, v.last, v.cutCount, v.held, v.how
  local liquidation, price, unfloored, cost, expired = v.liquidation, v.price, v.unfloored, v.cost, v.expired
  local s = ns.settings
  local function Explain(r)
    tooltip:AddLine(("    A %dh listing sells about %d%% of the time%s. Expected to net %s listed at %s, vs %s to %s."):format(
      s.listHours, r.chance * 100 + 0.5, expired > 0 and (" (after %d expired)"):format(expired) or "",
      ns.Money(math.max(0, math.floor(r.keep))), ns.Money(price), ns.Money(liquidation), how), 0.7, 0.7, 0.7, true)
  end
  if cutCount > 0 then
    tooltip:AddLine(("  |cffff8040Cut your losses|r on %s: %s for %s%s rather than relist."):format(
      held > 1 and ("%d of your %d"):format(cutCount, held) or "this one", how, ns.Money(liquidation),
      cutCount > 1 and " each" or ""), 1, 1, 1, true)
    Explain(last)
  elseif first.best == "below" or last.best == "below" then
    local r = last.best == "below" and last or first
    tooltip:AddLine(("  |cffffd100Selling below break-even pays more:|r list at %s (you paid %s)."):format(
      ns.Money(unfloored), ns.Money(cost)), 1, 1, 1, true)
    tooltip:AddLine(("    Expected to net %s, vs %s holding at %s or %s to %s."):format(ns.Money(math.floor(r.below)),
      ns.Money(math.max(0, math.floor(r.keep))), ns.Money(price), ns.Money(liquidation), how), 0.7, 0.7, 0.7, true)
  elseif last.more then
    tooltip:AddLine(("  Keep listing: about %d more expired %dh listing%s before %sing pays more."):format(
      last.more, s.listHours, last.more == 1 and "" or "s", how), 0.7, 0.7, 0.7, true)
  elseif last.best == "keep" then
    tooltip:AddLine(("  Keep listing: 100+ more expired %dh listings before %sing pays more."):format(s.listHours, how),
      0.7, 0.7, 0.7, true)
  end
end

--- For the bag icons: how many copies of this item to vendor / disenchant, and which.
--- Cached briefly, since every bag slot asks.
local verdictCache = {}
function ns.CutLossesFor(link)
  local name = link and Logic.NameFromLink(link)
  if not name or not ns.Ledger or not ns.Ledger.CostOf(name) then return nil end
  local hit = verdictCache[name]
  if hit and GetTime() - hit.at < 10 then return hit.v end
  local ok, advice = pcall(ns.Advice, link)
  local v = ok and advice and CutLossesVerdict(advice) or nil
  verdictCache[name] = { at = GetTime(), v = v }
  return v
end
function ns.ClearCutLossesCache() verdictCache = {} end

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
  pcall(AddCutLosses, tooltip, advice)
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
