-- Two-click buying: "Find" re-checks the auction is still listed at the flagged price,
-- then "Buy" places the buyout. Each purchase happens on your own click, which the game requires.
local _, ns = ...
local Logic = ns.Logic

local Buyer = {}
ns.Buyer = Buyer

Buyer.state = "idle" -- idle | searching | ready | buying
Buyer.deal = nil
Buyer.result = nil

local function SetState(state, status)
  Buyer.state = state
  if status then ns.status = status end
  if ns.UI then ns.UI.Refresh() end
end

local function RemoveDeal(deal)
  for i = #ns.deals, 1, -1 do
    if ns.deals[i] == deal then table.remove(ns.deals, i) end
  end
end

local function ItemLevel(link)
  if C_Item and C_Item.GetDetailedItemLevelInfo then
    return C_Item.GetDetailedItemLevelInfo(link) or 0
  end
  if GetDetailedItemLevelInfo then return GetDetailedItemLevelInfo(link) or 0 end
  return 0
end

local function SendNext()
  local key = table.remove(Buyer.tries, 1)
  if not key then
    RemoveDeal(Buyer.deal)
    Buyer.deal = nil
    return SetState("idle", "That auction is gone or no longer at that price.")
  end
  Buyer.key = key
  SetState("searching", "Looking up " .. (Buyer.deal.display or Buyer.deal.link or "item") .. "...")
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false } }
  C_AuctionHouse.SendSearchQuery(key, sorts, true)
end

function Buyer.Find(deal)
  if not deal then return end
  if Buyer.state == "searching" or Buyer.state == "buying" then return end
  Buyer.deal = deal
  Buyer.result = nil
  -- Exact variant first (item, item level, suffix); then the plain item as a fallback,
  -- in case Forever stores suffixes differently from the legacy suffix field.
  Buyer.tries = {
    -- Summary-mode deals carry the exact item key from Auctionator's scan.
    deal.itemKey or C_AuctionHouse.MakeItemKey(deal.itemID, ItemLevel(deal.link), deal.suffixID or 0),
    C_AuctionHouse.MakeItemKey(deal.itemID),
  }
  SendNext()
end

ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(itemKey)
  if Buyer.state ~= "searching" or not Buyer.key then return end
  if not itemKey or itemKey.itemID ~= Buyer.key.itemID then return end
  local deal = Buyer.deal
  local wantName = deal.name or Logic.NameFromLink(deal.link)
  local best
  local n = C_AuctionHouse.GetNumItemSearchResults(Buyer.key) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(Buyer.key, i)
    if r and r.buyoutAmount and r.buyoutAmount > 0 and not r.containsOwnerItem
        and Logic.NameFromLink(r.itemLink) == wantName
        and r.buyoutAmount <= deal.buyout
        and (not best or r.buyoutAmount < best.buyoutAmount) then
      best = r
    end
  end
  if best then
    Buyer.result = best
    SetState("ready", ("Found at %s. Click Buy to purchase."):format(ns.Money(best.buyoutAmount)))
  else
    SendNext()
  end
end)

--- Must be called from a button click (hardware event).
function Buyer.Buy()
  local r = Buyer.result
  if Buyer.state ~= "ready" or not r then return end
  local s = ns.settings
  if s.maxBuyout > 0 and r.buyoutAmount > s.maxBuyout then
    return SetState("idle", "Above your max buyout - not buying.")
  end
  if GetMoney() < r.buyoutAmount then
    return SetState("ready", "Not enough gold.")
  end
  Buyer.pending = { deal = Buyer.deal, result = r }
  SetState("buying", "Buying...")
  C_AuctionHouse.PlaceBid(r.auctionID, r.buyoutAmount)
  -- If the client sends no confirmation event, don't stay stuck on "Buying...".
  C_Timer.After(5, function()
    if Buyer.state == "buying" then
      Buyer.pending = nil
      SetState("idle", "Purchase sent - check your mailbox.")
    end
  end)
end

local function OnBought()
  local p = Buyer.pending
  if not p then return end
  Buyer.pending = nil
  table.insert(ns.db.purchases, {
    time = GetServerTime(),
    link = p.result.itemLink or p.deal.link,
    price = p.result.buyoutAmount,
    value = p.deal.value,
    expectedProfit = math.floor(p.deal.value * (1 - ns.settings.ahCut) * (p.deal.count or 1) - p.result.buyoutAmount),
  })
  while #ns.db.purchases > 500 do table.remove(ns.db.purchases, 1) end
  RemoveDeal(p.deal)
  Buyer.deal, Buyer.result = nil, nil
  SetState("idle", "Bought " .. (p.result.itemLink or "item") .. " for " .. ns.Money(p.result.buyoutAmount))
end

ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  if Buyer.pending and Buyer.pending.result.auctionID == auctionID then OnBought() end
end)

ns.On("AUCTION_HOUSE_SHOW_NOTIFICATION", function()
  if Buyer.state == "buying" then OnBought() end
end)

ns.On("AUCTION_HOUSE_SHOW_ERROR", function()
  if Buyer.state == "buying" then
    Buyer.pending = nil
    SetState("idle", "The auction house refused the purchase (sold already, or not enough gold).")
  end
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  Buyer.state, Buyer.deal, Buyer.result, Buyer.pending = "idle", nil, nil, nil
end)
