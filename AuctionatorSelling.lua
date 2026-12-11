-- Sets the price on Auctionator's Selling tab for suffixed greens: the "list at" price,
-- or when nobody is listed at or below the value (or nobody at all), the higher of the
-- suffix's recent asking price and the cheapest other listing, up to the markup (see
-- Logic.ListingPrice). Auctionator picks its price right after it searches the item's current
-- listings (SaleItemFrame:ProcessItemResults); we run straight after that, use the same
-- search results to find the cheapest *other* listing of this exact suffix (not yours),
-- and replace the price. Anything without a value keeps Auctionator's price.
-- /ssn autoprice turns it off. You can still type over the price before posting.
local _, ns = ...
local Logic = ns.Logic

local hooked = false

--- Cheapest listing of this item + suffix in the search results that isn't yours, and
--- your own cheapest.
--- Other sellers' prices for this item + suffix in the search results, cheapest first,
--- and your own cheapest.
local function OtherPrices(itemKey, name)
  local others, own = {}, nil
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount and r.buyoutAmount > 0 and Logic.NameFromLink(r.itemLink) == name then
      local unit = math.floor(r.buyoutAmount / math.max(r.quantity or 1, 1))
      if ns.IsMyListing(r) then
        if not own or unit < own then own = unit end
      else
        others[#others + 1] = unit
      end
    end
  end
  table.sort(others)
  return others, n, own
end

local function Apply(saleItem, itemKey)
  if not ns.settings.autoPrice then return end
  local info = saleItem.itemInfo
  if not info or not info.itemLink or info.isCommodity then return end
  local name = Logic.NameFromLink(info.itemLink)
  local others, results, own = OtherPrices(itemKey, name)
  local lowest = others[1]
  local advice = ns.Advice(info.itemLink, results > 0 and (lowest or false) or nil)
  if not advice or not advice.resale or advice.resale <= 0 then return end

  -- Fresh listing data for the tooltip too.
  if results > 0 then
    ns.db.market[name] = { lowest = lowest, count = #others, time = GetServerTime() }
  end

  -- Don't undercut below what you paid (after the AH cut): skip listings cheaper than that.
  local undercut = ns.settings.undercut
  local cost, held
  if ns.Ledger then cost, held = ns.Ledger.CostOf(name) end
  local floor = Logic.BreakEven(cost, ns.settings.ahCut)
  local target, skipped = Logic.UndercutTarget(others, undercut, floor)

  -- Recent asking price for this suffix: Auctionator's history (daily lows), else own scans.
  local src = advice.sources or {}
  local recent = src.auctionator or src.history
  local markup = ns.settings.markup
  local price, reason = Logic.ListingPrice(advice.value, target, undercut, recent, markup)
  -- The asking price the markup was measured against: history, or the listing undercut
  -- if that's higher (as ListingPrice does).
  if target and (not recent or target - undercut > recent) then recent = target - undercut end
  if not price or price <= 0 then return end
  -- Never above your own cheapest listing of it: match it (no point undercutting yourself),
  -- unless that would be a loss.
  if own and price > own and (not floor or own >= floor) then price, reason = own, "own" end
  if floor and price < floor then price, reason = floor, "break-even" end
  saleItem:UpdateSalesPrice(price)

  local why = {
    undercut = ("1s under %s"):format(skipped > 0 and ("the next listing (" .. ns.Money(target) .. ")") or "the cheapest other"),
    value = "the value",
    own = "matching your own listing",
    ["break-even"] = ("your break-even (paid %s%s, plus the AH cut)"):format(ns.Money(cost or 0),
      (held or 1) > 1 and (" on average for the %d you hold"):format(held) or ""),
    recent = ("asking price %s, +%d%% over value (cap +%d%%)"):format(ns.Money(recent),
      (price / advice.value - 1) * 100 + 0.5, markup * 100 + 0.5),
    ["markup cap"] = ("asking price %s, capped at +%d%% over value"):format(ns.Money(recent), markup * 100 + 0.5),
  }
  if undercut ~= 100 then why.undercut = why.undercut:gsub("^1s", ns.Money(undercut)) end
  local notes = { "value " .. ns.Money(advice.value), lowest and ("cheapest other " .. ns.Money(lowest)) or "no others listed" }
  if floor and reason ~= "break-even" then notes[#notes + 1] = "break-even " .. ns.Money(floor) end
  if skipped > 0 then
    notes[#notes + 1] = ("|cffff8040skipped %d cheaper listing%s: under them you'd get back less than the %s you paid%s|r"):format(
      skipped, skipped == 1 and "" or "s", ns.Money(cost), (held or 1) > 1 and " on average" or "")
  end
  ns.Print(("Set the price to %s: %s (%s)."):format(ns.Money(price), why[reason] or reason, table.concat(notes, ", ")))
end

local function FindSaleItem()
  local ah = AuctionHouseFrame
  local selling = ah and ah.AuctionatorSellingFrame
  if selling and selling.SaleItemFrame then return selling.SaleItemFrame end
  -- Fall back to looking for it among the auction house window's children.
  for _, child in ipairs(ah and { ah:GetChildren() } or {}) do
    if type(child) == "table" and child.SaleItemFrame and child.SaleItemFrame.ProcessItemResults then
      return child.SaleItemFrame
    end
  end
  return nil
end

local function Hook()
  if hooked then return end
  local saleItem = FindSaleItem()
  if not saleItem or type(saleItem.ProcessItemResults) ~= "function"
      or type(saleItem.UpdateSalesPrice) ~= "function" then
    return
  end
  hooked = true
  hooksecurefunc(saleItem, "ProcessItemResults", function(self, itemKey)
    local ok, err = pcall(Apply, self, itemKey)
    if not ok then ns.Print("Couldn't set the listing price:", err) end
  end)
end

ns.On("AUCTION_HOUSE_SHOW", function()
  -- Auctionator builds its tabs when the auction house first opens.
  C_Timer.After(1, Hook)
  C_Timer.After(3, Hook)
end)
