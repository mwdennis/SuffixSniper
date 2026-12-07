-- Sets the price on Auctionator's Selling tab to Suffix Sniper's "list at" price for
-- suffixed greens. Auctionator picks its price right after it searches the item's current
-- listings (SaleItemFrame:ProcessItemResults); we run straight after that, use the same
-- search results to find the cheapest *other* listing of this exact suffix (not yours),
-- and replace the price. Anything without a value keeps Auctionator's price.
-- /ssn autoprice turns it off. You can still type over the price before posting.
local _, ns = ...
local Logic = ns.Logic

local hooked = false

--- Cheapest listing of this item + suffix in the search results that isn't yours.
local function LowestOther(itemKey, name)
  local lowest
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and not r.containsOwnerItem and r.buyoutAmount and r.buyoutAmount > 0
        and Logic.NameFromLink(r.itemLink) == name then
      local unit = r.buyoutAmount / math.max(r.quantity or 1, 1)
      if not lowest or unit < lowest then lowest = unit end
    end
  end
  return lowest and math.floor(lowest), n
end

local function Apply(saleItem, itemKey)
  if not ns.settings.autoPrice then return end
  local info = saleItem.itemInfo
  if not info or not info.itemLink or info.isCommodity then return end
  local name = Logic.NameFromLink(info.itemLink)
  local lowest, results = LowestOther(itemKey, name)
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

  saleItem:UpdateSalesPrice(advice.resale)
  ns.Print(("Set the price to %s (value %s%s)."):format(ns.Money(advice.resale), ns.Money(advice.value),
    lowest and (", cheapest other " .. ns.Money(lowest)) or ", no others listed"))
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
