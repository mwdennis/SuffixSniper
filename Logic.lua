-- Pure logic with no WoW API calls, so it can be unit-tested outside the game (see spec/).
local _, ns = ...
ns = ns or {}

local Logic = {}
ns.Logic = Logic

local floor = math.floor

--- Median of a list of numbers (nil for an empty list). Does not modify the input.
function Logic.Median(values)
  local n = #values
  if n == 0 then return nil end
  local t = {}
  for i = 1, n do t[i] = values[i] end
  table.sort(t)
  if n % 2 == 1 then
    return t[(n + 1) / 2]
  end
  return floor((t[n / 2] + t[n / 2 + 1]) / 2)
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
--- s: settings { ahCut, minProfit, minDiscount, maxBuyout, baseTolerance }.
--- Returns a result table, or nil when the listing is not a deal.
function Logic.EvaluateListing(buyout, count, value, basePrice, s)
  if not value or value <= 0 or not buyout or buyout <= 0 then return nil end
  count = (count and count > 0) and count or 1
  local unit = buyout / count
  local profit = floor((value * (1 - (s.ahCut or 0.05)) - unit) * count + 0.5)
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
--- sources: { history = n|nil, tsm = n|nil, auctionator = n|nil }
--- mode "history" (default): own per-suffix history, then Auctionator's per-suffix
--- history, then TSM (which may not tell Forever's suffixes apart).
--- mode "tsm": TSM, then history, then Auctionator.
--- mode "conservative": the lowest of all available sources.
function Logic.ChooseValue(sources, mode)
  if mode == "conservative" then
    local best, label
    for _, key in ipairs({ "history", "tsm", "auctionator" }) do
      local v = sources[key]
      if v and v > 0 and (not best or v < best) then best, label = v, key end
    end
    return best, label
  end
  local order = (mode == "tsm") and { "tsm", "history", "auctionator" }
    or { "history", "auctionator", "tsm" }
  for _, key in ipairs(order) do
    local v = sources[key]
    if v and v > 0 then return v, key end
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
