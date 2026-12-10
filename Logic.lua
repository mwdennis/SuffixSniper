-- Pure logic with no WoW API calls, so it can be unit-tested outside the game (see spec/).
local _, ns = ...
ns = ns or {}

local Logic = {}
ns.Logic = Logic

local floor = math.floor

--- Median of a list of numbers (nil for an empty list). Does not modify the input.
--- Rounds down to whole copper unless keepFraction is set (for ratios).
function Logic.Median(values, keepFraction)
  local n = #values
  if n == 0 then return nil end
  local t = {}
  for i = 1, n do t[i] = values[i] end
  table.sort(t)
  if n % 2 == 1 then
    return t[(n + 1) / 2]
  end
  local mid = (t[n / 2] + t[n / 2 + 1]) / 2
  return keepFraction and mid or floor(mid)
end

--- Display name inside an item link: "|cff1eff00|Hitem:...|h[Bandit's Cloak of the Monkey]|h|r" -> "Bandit's Cloak of the Monkey"
function Logic.NameFromLink(link)
  if type(link) ~= "string" then return nil end
  return link:match("|h%[(.-)%]|h")
end

function Logic.ItemIDFromLink(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("item:(%d+)"))
end

--- Numeric fields of an item link's "item:" string, starting with the itemID.
function Logic.LinkFields(link)
  if type(link) ~= "string" then return {} end
  local s = link:match("item:([%-%d:]*)")
  local fields = {}
  if not s then return fields end
  for field in (s .. ":"):gmatch("([^:]*):") do
    fields[#fields + 1] = tonumber(field) or 0
  end
  return fields
end

--- Legacy random-suffix id (7th field of the item string), 0 if absent.
function Logic.SuffixIDFromLink(link)
  return Logic.LinkFields(link)[7] or 0
end

--- "Bandit's Cloak of the Monkey" with base "Bandit's Cloak" -> "of the Monkey".
--- Returns nil when the item has no suffix. Comparing against the base name (rather than
--- pattern-matching " of ") avoids misreading fixed names such as "Blade of Cunning".
function Logic.ParseSuffix(fullName, baseName)
  if not fullName or not baseName then return nil end
  local b = #baseName
  if #fullName <= b + 1 then return nil end
  if fullName:sub(1, b) ~= baseName or fullName:sub(b + 1, b + 1) ~= " " then return nil end
  return fullName:sub(b + 2)
end

--- Is this suffix worth hunting? Either it is on the user's list, or the data says it sells
--- for at least autoRatio x what the item's other suffixes sell for.
function Logic.IsPremium(suffix, premiumList, suffixValue, baseValue, autoRatio)
  if not suffix then return false end
  local lower = suffix:lower()
  for _, s in ipairs(premiumList or {}) do
    if s:lower() == lower then return true, "list" end
  end
  if autoRatio and autoRatio > 0 and suffixValue and baseValue and baseValue > 0
      and suffixValue >= baseValue * autoRatio then
    return true, "auto"
  end
  return false
end

function Logic.DayNumber(t)
  return floor(t / 86400)
end

--- History is stored per variant as { [day] = { sum, n } } of per-scan median unit buyouts.
function Logic.RecordDay(variantHist, day, value)
  local entry = variantHist[day]
  if entry then
    entry[1] = entry[1] + value
    entry[2] = entry[2] + 1
  else
    variantHist[day] = { value, 1 }
  end
end

function Logic.Prune(variantHist, minDay)
  for day in pairs(variantHist) do
    if day < minDay then variantHist[day] = nil end
  end
end

--- Median of the daily averages. Returns value, days; value is nil if fewer than minDays.
function Logic.MarketValue(variantHist, minDays)
  if not variantHist then return nil, 0 end
  local daily = {}
  for _, entry in pairs(variantHist) do
    daily[#daily + 1] = floor(entry[1] / entry[2])
  end
  if #daily < (minDays or 1) then return nil, #daily end
  return Logic.Median(daily), #daily
end

--- Decide whether one auction is worth buying.
--- buyout: total buyout in copper; count: stack size; value: expected unit sale price;
--- basePrice: what non-premium versions of the item sell for (optional);
--- s: settings { ahCut, minProfit, minDiscount, maxBuyout, baseTolerance };
--- extraCost: expected extra cost of reselling it, e.g. relisting deposits (optional).
--- Returns a result table, or nil when the listing is not a deal.
function Logic.EvaluateListing(buyout, count, value, basePrice, s, extraCost)
  if not value or value <= 0 or not buyout or buyout <= 0 then return nil end
  count = (count and count > 0) and count or 1
  local unit = buyout / count
  local profit = floor((value * (1 - (s.ahCut or 0.05)) - unit) * count - (extraCost or 0) + 0.5)
  local discount = 1 - unit / value
  if profit < (s.minProfit or 0) then return nil end
  if discount < (s.minDiscount or 0) then return nil end
  if s.maxBuyout and s.maxBuyout > 0 and buyout > s.maxBuyout then return nil end
  local pricedAsBase = false
  if basePrice and basePrice > 0 then
    pricedAsBase = unit <= basePrice * (s.baseTolerance or 1.25)
  end
  return {
    unit = floor(unit),
    profit = profit,
    discount = discount,
    pricedAsBase = pricedAsBase,
  }
end

--- Pick the value to trust from the available sources.
--- sources (any may be nil):
---   sales        median of our own sales of this exact item + suffix (enough of them)
---   history      our own per-suffix scan history, with historyDays
---   auctionator  Auctionator's per-suffix price history, with auctionatorDays
---   model        TSM's sale price for the plain item x the suffix's learned premium
--- "Direct" evidence is about this exact item + suffix: sales, then history, then
--- Auctionator. Modes:
---   "blend" (default): your own sales alone when there are enough; otherwise the average
---       of the per-suffix history and the model when both exist, or whichever exists.
---       With blendDays > 0, history covering that many days is used alone instead.
---   "history": direct evidence, else the model
---   "model":   the model, else direct evidence
---   "conservative": the lowest of all of them
---   Guard (blend and history modes): per-suffix history more than guardRatio x the model
---       is treated as unreliable (typically one seller's asking price that never sells),
---       and the model is used instead, labelled "uncertain". 0 turns the guard off.
function Logic.ChooseValue(sources, mode, blendDays, guardRatio)
  local direct, label, days
  if sources.sales then
    direct, label, days = sources.sales, "sales", math.huge
  elseif sources.history then
    direct, label, days = sources.history, "history", sources.historyDays or 0
  elseif sources.auctionator then
    direct, label, days = sources.auctionator, "auctionator", sources.auctionatorDays or 0
  end
  local model = sources.model
  if model and model <= 0 then model = nil end
  if direct and model and label ~= "sales" and (guardRatio or 0) > 0 and direct > model * guardRatio
      and mode ~= "conservative" and mode ~= "model" then
    return model, "uncertain"
  end

  if mode == "conservative" then
    local best, bestLabel
    for _, key in ipairs({ "sales", "history", "auctionator", "model" }) do
      local v = sources[key]
      if v and v > 0 and (not best or v < best) then best, bestLabel = v, key end
    end
    return best, bestLabel
  elseif mode == "model" then
    if model then return model, "model" end
    return direct, label
  elseif mode == "history" then
    if direct then return direct, label end
    return model, model and "model" or nil
  end
  -- blend
  if direct and (label == "sales" or not model) then return direct, label end
  if direct and (blendDays or 0) > 0 and days >= blendDays then return direct, label end
  if direct and model then return floor((direct + model) / 2 + 0.5), "blend" end
  return model, model and "model" or nil
end

--- How much more a suffix sells for than the typical suffix of the same item, learned
--- across all items. items: { [itemID] = { band = number|nil, suffixes = { [suffix] = price } } }.
--- Each item with at least minVariants priced suffixes gives every one of its suffixes a
--- sample: price / median price of the item's suffixes. Returns
--- { [suffix] = { all = median ratio, n = samples, bands = { [band] = median ratio } } },
--- keeping only medians backed by at least minSamples samples.
function Logic.SuffixPremiums(items, minVariants, minSamples)
  local samples = {}
  for _, item in pairs(items) do
    local prices = {}
    for _, v in pairs(item.suffixes) do prices[#prices + 1] = v end
    if #prices >= (minVariants or 3) then
      local mid = Logic.Median(prices, true)
      if mid and mid > 0 then
        for suffix, v in pairs(item.suffixes) do
          local t = samples[suffix] or { all = {}, bands = {} }
          samples[suffix] = t
          local ratio = v / mid
          t.all[#t.all + 1] = ratio
          if item.band then
            t.bands[item.band] = t.bands[item.band] or {}
            table.insert(t.bands[item.band], ratio)
          end
        end
      end
    end
  end
  local out = {}
  for suffix, t in pairs(samples) do
    if #t.all >= (minSamples or 5) then
      local entry = { all = Logic.Median(t.all, true), n = #t.all, bands = {} }
      for band, list in pairs(t.bands) do
        if #list >= (minSamples or 5) then entry.bands[band] = Logic.Median(list, true) end
      end
      out[suffix] = entry
    end
  end
  return out
end

--- This item's own premium for a suffix: its price / the median price of the item's
--- priced suffixes. prices: { [suffix] = price }. nil without the suffix's price or with
--- fewer than minVariants priced suffixes.
function Logic.ItemPremium(prices, suffix, minVariants)
  if not prices or not prices[suffix] then return nil end
  local all = {}
  for _, v in pairs(prices) do all[#all + 1] = v end
  if #all < (minVariants or 3) then return nil end
  local mid = Logic.Median(all, true)
  if not mid or mid <= 0 then return nil end
  return prices[suffix] / mid
end

--- Combine this item's own premium (backed by itemDays days of data) with the premium
--- across all items, weighing the cross-item one like priorDays days of data. Done on a
--- log scale, so 8x and 2x meet at 4x rather than 5x. With little data of its own (one
--- seller's prices for a few days) an item stays near the typical premium.
function Logic.ShrinkPremium(itemPremium, itemDays, crossPremium, priorDays)
  if not itemPremium or itemPremium <= 0 then return crossPremium end
  if not crossPremium or crossPremium <= 0 then return itemPremium end
  local n, k = itemDays or 0, priorDays or 7
  if n + k <= 0 then return itemPremium end
  return math.exp((n * math.log(itemPremium) + k * math.log(crossPremium)) / (n + k))
end

--- The premium for a suffix at an item-level band, falling back to all item levels.
function Logic.Premium(premiums, suffix, band)
  local e = premiums and premiums[suffix]
  if not e then return nil end
  return (band and e.bands[band]) or e.all
end

--- Item levels grouped in tens (premiums differ a lot between low and high level gear).
function Logic.LevelBand(itemLevel)
  if not itemLevel or itemLevel <= 0 then return nil end
  return floor(itemLevel / 10) * 10
end

--- WoW Forever faction auction house deposit: a share of the vendor price by listing
--- duration (2h 5%, 8h 20%, 24h 60%), at least 1 copper.
Logic.DEPOSIT_RATES = { [2] = 0.05, [8] = 0.20, [24] = 0.60 }

function Logic.Deposit(vendorPrice, hours)
  local rate = Logic.DEPOSIT_RATES[hours]
  if not rate or not vendorPrice or vendorPrice <= 0 then return 0 end
  return math.max(1, floor(vendorPrice * rate))
end

--- Expected extra deposits before an item sells: with a sale rate of 25% it takes about
--- 4 listings, i.e. 3 that expire. Rates under 5% are treated as 5%.
function Logic.RelistCost(deposit, saleRate)
  if not deposit or deposit <= 0 or not saleRate or saleRate <= 0 then return 0 end
  local rate = math.max(math.min(saleRate, 1), 0.05)
  return floor(deposit * (1 / rate - 1) + 0.5)
end

--- Does the item sell often enough? Unknown figures (nil) pass; a threshold of 0 is off.
--- Returns ok, reason.
function Logic.PassesSellThrough(saleRate, soldPerDay, s)
  if saleRate and (s.minSaleRate or 0) > 0 and saleRate < s.minSaleRate then
    return false, "sale rate"
  end
  if soldPerDay and (s.minSoldPerDay or 0) > 0 and soldPerDay < s.minSoldPerDay then
    return false, "sold per day"
  end
  return true
end

--- What you can realistically resell for: the value, but no more than just under the
--- cheapest competing listing of the same item + suffix (undercut by `undercut` copper).
--- Which of a suffix's cheapest listings to buy. Buying the k cheapest means reselling
--- just under the (k+1)th listing, or at the value once none are left below it, so buying
--- several can pay when buying one doesn't. prices: unit prices of single-item listings,
--- cheapest first. owned: units of this suffix already bought (paid for; they sell at the
--- same resale). Every unit bought must pass EvaluateListing at that resale, and owned +
--- bought stays within maxQty. Returns the most profitable plan
--- { count, resale, total, cost, discount, pricedAsBase, profits }, or nil if buying
--- doesn't pay (with units owned: if it doesn't beat stopping).
function Logic.BuyPlan(prices, value, basePrice, s, relistCost, maxQty, owned)
  if not value or value <= 0 or not prices or #prices == 0 then return nil end
  owned = owned or 0
  relistCost = relistCost or 0
  local cut = 1 - (s.ahCut or 0.05)
  local function OwnedNet(resale) return owned * floor(resale * cut - relistCost + 0.5) end
  local best
  local limit = math.min(#prices, math.max(0, (maxQty or 1) - owned))
  for k = 1, limit do
    local resale = Logic.ResalePrice(value, prices[k + 1], s.undercut)
    local total, cost, profits, first = 0, 0, {}, nil
    for i = 1, k do
      local r = Logic.EvaluateListing(prices[i], 1, resale, basePrice, s, relistCost)
      if not r then total = nil break end
      first = first or r
      profits[i] = r.profit
      total = total + r.profit
      cost = cost + prices[i]
    end
    if total then
      total = total + OwnedNet(resale)
      if not best or total > best.total then
        best = { count = k, resale = resale, total = total, cost = cost, profits = profits,
          discount = first.discount, pricedAsBase = first.pricedAsBase }
      end
    end
  end
  if best and owned > 0 then
    local stop = OwnedNet(Logic.ResalePrice(value, prices[1], s.undercut))
    if best.total <= stop then return nil end
  end
  return best
end

--- Profit from flips: each sale matched to the earliest earlier purchase of the same item +
--- suffix (sales of things you didn't buy with Suffix Sniper don't count). purchases:
--- { name, price, time }; sales: { name, price, cut, time }; lost: deposits forfeited on
--- expired or cancelled listings, { deposit, time }. since: list of start times. A sale
--- marked pending (sold, gold not delivered) is matched to its purchase, so it isn't
--- held any more, but isn't in the totals until its gold arrives. Returns
--- totals per start time { profit, sold, gross, cut, cost, lost } and what's still held
--- (bought, not sold): holdingCount, holdingCost, the count per item name, and per item
--- name the average paid for the ones held.
function Logic.LedgerStats(purchases, sales, lost, since)
  local open = {}
  for _, p in ipairs(purchases) do
    if p.name then
      open[p.name] = open[p.name] or {}
      table.insert(open[p.name], p)
    end
  end
  for _, list in pairs(open) do table.sort(list, function(a, b) return (a.time or 0) < (b.time or 0) end) end
  local ordered = {}
  for i, sale in ipairs(sales) do ordered[i] = sale end
  table.sort(ordered, function(a, b) return (a.time or 0) < (b.time or 0) end)

  local totals = {}
  for i, start in ipairs(since) do
    totals[i] = { since = start, profit = 0, sold = 0, gross = 0, cut = 0, cost = 0, lost = 0, byChar = {},
      disposed = { count = 0, got = 0, cost = 0 } } -- vendored / disenchanted
  end
  -- Per character (who sold it, or whose listing expired); "" for records from before
  -- characters were recorded.
  local function Char(t, char)
    char = char or ""
    t.byChar[char] = t.byChar[char] or { sold = 0, profit = 0 }
    return t.byChar[char]
  end
  for _, sale in ipairs(ordered) do
    local list = open[sale.name]
    if list then
      for i, p in ipairs(list) do
        if (p.time or 0) <= (sale.time or 0) then
          table.remove(list, i)
          for _, t in ipairs(sale.pending and {} or totals) do
            if (sale.time or 0) >= t.since then
              t.sold = t.sold + 1
              t.gross = t.gross + (sale.price or 0)
              t.cut = t.cut + (sale.cut or 0)
              t.cost = t.cost + (p.price or 0)
              if sale.via == "vendor" or sale.via == "disenchant" then
                t.disposed.count = t.disposed.count + 1
                t.disposed.got = t.disposed.got + (sale.price or 0) - (sale.cut or 0)
                t.disposed.cost = t.disposed.cost + (p.price or 0)
              end
              local c = Char(t, sale.char)
              c.sold = c.sold + 1
              c.profit = c.profit + (sale.price or 0) - (sale.cut or 0) - (p.price or 0)
            end
          end
          break
        end
      end
    end
  end
  for _, l in ipairs(lost or {}) do
    for _, t in ipairs(totals) do
      if (l.time or 0) >= t.since then
        t.lost = t.lost + (l.deposit or 0)
        local c = Char(t, l.char)
        c.profit = c.profit - (l.deposit or 0)
      end
    end
  end
  for _, t in ipairs(totals) do t.profit = t.gross - t.cut - t.cost - t.lost end

  local holdingCount, holdingCost, byName, avgCost = 0, 0, {}, {}
  for name, list in pairs(open) do
    local sum = 0
    for _, p in ipairs(list) do
      holdingCount = holdingCount + 1
      holdingCost = holdingCost + (p.price or 0)
      sum = sum + (p.price or 0)
    end
    if #list > 0 then
      byName[name] = #list
      avgCost[name] = math.floor(sum / #list + 0.5)
    end
  end
  return totals, holdingCount, holdingCost, byName, avgCost
end

--- Keep relisting a held item, sell it below break-even, or vendor / disenchant it?
--- Looks forward only: what you paid is spent either way. o:
---   price        what you'd list at now (competition, markup, break-even floor)
---   market       what you'd list at without the floor (nil if the same)
---   cut          AH cut (0.05)
---   deposit      deposit per listing (lost each time it expires)
---   liquidation  better of vendor price and disenchant value
---   rate         TSM sale rate (share of listings that sell)
---   trust        how many listings TSM's rate counts as (evidence weight)
---   expiries     times this copy has expired so far, in 8-hour listings (a 24-hour
---                expiry counts 3, a 2-hour one 1/4)
---   position     place in the queue of listings at or below your price (1 = first)
---   hours        how long you'll relist for (8 by default); TSM's rate is taken to be
---                per 8-hour listing, and a listing of h hours sells with chance
---                1 - (1 - c)^(h/8)
--- Expected net from listing at p with chance c per listing: p * (1 - cut) less the
--- deposits lost before it sells, deposit * (1/c - 1). Each expiry lowers c:
--- trust * rate / (trust + expiries), split by queue position.
--- Returns { keep, below, liquidation, chance, best = "keep" | "below" | "liquidate",
--- more = further expiries (of your relisting length) before liquidating wins, when keeping
--- is best }, or nil.
function Logic.CutLosses(o)
  if not o.price or not o.rate or o.rate <= 0 or not o.liquidation then return nil end
  local trust, cut, deposit = o.trust or 10, o.cut or 0.05, o.deposit or 0
  local span = (o.hours or 8) / 8
  local function Chance(extra, position)
    local per8 = trust * o.rate / (trust + (o.expiries or 0) + extra * span) / math.max(1, position or 1)
    per8 = math.min(per8, 0.999)
    return 1 - (1 - per8) ^ span
  end
  local function Net(p, c)
    if c <= 0 then return -math.huge end
    return p * (1 - cut) - deposit * (1 / math.min(c, 1) - 1)
  end
  local chance = Chance(0, o.position)
  local out = { liquidation = o.liquidation, chance = math.min(chance, 1), keep = Net(o.price, chance) }
  if o.market and o.market < o.price then
    out.below = Net(o.market, Chance(0, 1)) -- under everyone: first in line
    out.belowChance = math.min(Chance(0, 1), 1)
  end
  out.best = "keep"
  local bestNet = out.keep
  if out.below and out.below > bestNet then out.best, bestNet = "below", out.below end
  if o.liquidation >= bestNet then out.best = "liquidate" end
  if out.best == "keep" then
    for extra = 1, 99 do
      if Net(o.price, Chance(extra, o.position)) <= o.liquidation then
        out.more = extra
        break
      end
    end
  end
  return out
end

--- Lowest price that gets back what you paid after the AH cut.
function Logic.BreakEven(cost, ahCut)
  if not cost or cost <= 0 then return nil end
  return math.ceil(cost / (1 - (ahCut or 0.05)))
end

--- The cheapest other listing worth undercutting: the first (prices sorted, cheapest first)
--- that leaves at least the floor after the undercut. Returns it (or nil) and how many
--- cheaper ones were skipped.
function Logic.UndercutTarget(prices, undercut, minPrice)
  for i, price in ipairs(prices) do
    if not minPrice or price - (undercut or 0) >= minPrice then return price, i - 1 end
  end
  return nil, #prices
end

function Logic.ResalePrice(value, lowestCompetitor, undercut)
  if not value then return nil end
  if lowestCompetitor and lowestCompetitor > 0 then
    return math.max(0, math.min(value, lowestCompetitor - (undercut or 0)))
  end
  return value
end

--- The price to post at on Auctionator's Selling tab.
---  - Someone is listed at or below the value: undercut them (like ResalePrice).
---  - Otherwise (all others above the value, or none listed): the suffix's recent asking
---    price if it's above the value, but at most `markup` above the value (0.25 = +25%)
---    and still `undercut` under the cheapest other listing.
--- Returns price, reason: "undercut" | "value" | "recent" | "markup cap" (the cap applied).
function Logic.ListingPrice(value, lowestOther, undercut, recentAsk, markup)
  if not value or value <= 0 then return nil end
  undercut = undercut or 0
  if lowestOther and lowestOther > 0 and lowestOther - undercut <= value then
    return math.max(0, lowestOther - undercut), "undercut"
  end
  local price, reason = value, "value"
  -- Live listings above the value count as asking prices too, so the markup still
  -- applies when there's no recent history for this suffix.
  if lowestOther and lowestOther > 0 then
    local live = lowestOther - undercut
    if not recentAsk or live > recentAsk then recentAsk = live end
  end
  if recentAsk and recentAsk > value then
    local cap = floor(value * (1 + (markup or 0)))
    if recentAsk > cap then
      price, reason = cap, "markup cap"
    else
      price, reason = recentAsk, "recent"
    end
  end
  if lowestOther and lowestOther > 0 and price > lowestOther - undercut then
    price, reason = lowestOther - undercut, "undercut"
  end
  return math.max(price, value), reason
end

--- Sorted unit prices of a variant's listings, and for listing i the cheapest of the others.
function Logic.LowestOther(sortedPrices, ownPrice)
  -- The listing itself is one of the entries at its own price; skip one copy of it.
  local skipped = false
  for _, p in ipairs(sortedPrices) do
    if not skipped and p == ownPrice then
      skipped = true
    else
      return p
    end
  end
  return nil
end

--- "12.5" / "12g" / "12g50s" / "50s" -> copper
function Logic.ParseGold(text)
  if type(text) ~= "string" then return nil end
  text = text:lower():gsub("%s", "")
  local n = tonumber(text)
  if n then return floor(n * 10000 + 0.5) end
  local g = tonumber(text:match("(%d+)g")) or 0
  local sv = tonumber(text:match("(%d+)s")) or 0
  local c = tonumber(text:match("(%d+)c")) or 0
  if g == 0 and sv == 0 and c == 0 then return nil end
  return g * 10000 + sv * 100 + c
end

return ns
