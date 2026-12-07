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
local function LowestOther(itemKey, name)
  local lowest, own
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount and r.buyoutAmount > 0 and Logic.NameFromLink(r.itemLink) == name then
      local unit = r.buyoutAmount / math.max(r.quantity or 1, 1)
      if r.containsOwnerItem then
        if not own or unit < own then own = unit end
      elseif not lowest or unit < lowest then
        lowest = unit
      end
    end
  end
  return lowest and math.floor(lowest), n, own and math.floor(own)
end

local function Apply(saleItem, itemKey)
  if not ns.settings.autoPrice then return end
  local info = saleItem.itemInfo
  if not info or not info.itemLink or info.isCommodity then return end
  local name = Logic.NameFromLink(info.itemLink)
  local lowest, results, own = LowestOther(itemKey, name)
  local advice = ns.Advice(info.itemLink, results > 0 and (lowest or false) or nil)
  if not advice or not advice.resale or advice.resale <= 0 then return end

  -- Fresh listing data for the tooltip too.
  if results > 0 then
    local count = 0
    for i = 1, results do
      local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
      if r and not r.containsOwnerItem and Logic.NameFromLink(r.itemLink) == name then count = count + 1 end
    end
    ns.db.market[name] = { lowest = lowest, count = count, time = GetServerTime() }
  end

  -- Recent asking price for this suffix: Auctionator's history (daily lows), else own scans.
  local src = advice.sources or {}
  local recent = src.auctionator or src.history
  local markup = ns.settings.markup
  local price, reason = Logic.ListingPrice(advice.value, lowest, ns.settings.undercut, recent, markup)
  -- The asking price the markup was measured against: history, or the cheapest other
  -- listing if that's higher (as ListingPrice does).
  if lowest and (not recent or lowest - ns.settings.undercut > recent) then
    recent = lowest - ns.settings.undercut
  end
  if not price or price <= 0 then return end
  -- Never above your own cheapest listing of it: match it (no point undercutting yourself).
  if own and price > own then price, reason = own, "own" end
  saleItem:UpdateSalesPrice(price)

  local why = {
    undercut = "1s under the cheapest other",
    value = "the value",
    own = "matching your own listing",
    recent = "asking price " .. ns.Money(recent),
    ["markup cap"] = ("asking price %s, capped at +%d%%"):format(ns.Money(recent), markup * 100 + 0.5),
  }
  if ns.settings.undercut ~= 100 then why.undercut = ns.Money(ns.settings.undercut) .. " under the cheapest other" end
  ns.Print(("Set the price to %s: %s (value %s, %s)."):format(ns.Money(price), why[reason] or reason,
    ns.Money(advice.value), lowest and ("cheapest other " .. ns.Money(lowest)) or "no others listed"))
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
