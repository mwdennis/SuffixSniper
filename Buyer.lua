-- Two-click buying: "Find" re-checks the auction is still listed at the flagged price,
-- then "Buy" places the buyout. Each purchase happens on your own click, which the game requires.
local _, ns = ...
local Logic = ns.Logic

local Buyer = {}
ns.Buyer = Buyer

Buyer.state = "idle" -- idle | searching | ready | buying
Buyer.deal = nil
Buyer.result = nil

--[[ Taint. Buying is a protected action: if, during the Buy click, our code reads any value
     that another addon's code created, the game treats the purchase as coming from that
     addon and blocks it (seen as "blocked Auctionator"). Deals built from Auctionator's
     scans and price history are full of such values. So the auction to buy is kept in a
     hidden font string: reading text back from the game returns a clean value, and the
     Buy click reads only that, your gold and your settings before placing the purchase. ]]
local holder = CreateFrame("Frame")
holder:Hide()
local readyStore = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")

local function StoreReady(auctionID, price)
  readyStore:SetText(("%d:%d"):format(auctionID, price))
end

local function ClearReady()
  readyStore:SetText("")
end

local function SetState(state, status)
  if state ~= "ready" then ClearReady() end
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

-- The lookup sends an item search and waits for ITEM_SEARCH_RESULTS_UPDATED. The auction
-- house throttles requests and silently drops ones sent too soon after others (Auctionator
-- sends plenty), so: wait until it's ready, give each request a few seconds, resend once,
-- then move on to the next way of looking the item up.
local TIMEOUT = 5
local timer
Buyer.debug = {}

local function CancelTimer()
  if timer then timer:Cancel() timer = nil end
end

local function ThrottleReady()
  return not C_AuctionHouse.IsThrottledMessageSystemReady or C_AuctionHouse.IsThrottledMessageSystemReady()
end

local SendNext, Send

--- Look through the results for our item + suffix at (or under) the flagged price.
--- Returns true if the lookup is finished (found, or moved on to the next attempt).
local function ProcessResults()
  if Buyer.state ~= "searching" or not Buyer.key then return false end
  local deal = Buyer.deal
  local wantName = deal.name or Logic.NameFromLink(deal.link)
  local n = C_AuctionHouse.GetNumItemSearchResults(Buyer.key) or 0
  local best, firstName
  local listings = {} -- every listing of this item + suffix (not yours), for the competition
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(Buyer.key, i)
    local name = r and Logic.NameFromLink(r.itemLink)
    firstName = firstName or name
    if r and r.buyoutAmount and r.buyoutAmount > 0 and not r.containsOwnerItem and name == wantName then
      listings[#listings + 1] = r
      if r.buyoutAmount <= deal.buyout and (not best or r.buyoutAmount < best.buyoutAmount) then
        best = r
      end
    end
  end
  Buyer.debug.results = n
  Buyer.debug.firstName = firstName
  CancelTimer()
  if best then
    Buyer.result = best
    StoreReady(best.auctionID, best.buyoutAmount)
    SetState("ready", Buyer.CheckCompetition(deal, best, listings))
  else
    SendNext()
  end
  return true
end

--- Now that every listing of the item + suffix is loaded, recheck the deal against the
--- others: you'll have to list just under the cheapest of them. Updates the deal's numbers
--- and the tooltip's market record, and returns the status message.
function Buyer.CheckCompetition(deal, best, listings)
  local s = ns.settings
  local others = {}
  for _, r in ipairs(listings) do
    if r ~= best then others[#others + 1] = r.buyoutAmount / math.max(r.quantity or 1, 1) end
  end
  table.sort(others)
  ns.db.market[deal.name] = { lowest = others[1] and math.floor(others[1]), count = #others, time = GetServerTime() }

  local resale = Logic.ResalePrice(deal.value, others[1], s.undercut)
  local r = Logic.EvaluateListing(best.buyoutAmount, 1, resale, deal.base, s, deal.relistCost)
  deal.resale, deal.competitorPrice, deal.others = resale, others[1], #others
  deal.otherPrices = others
  deal.link = deal.link or best.itemLink -- the exact auction, for the row tooltip
  local found = ("Found at %s."):format(ns.Money(best.buyoutAmount))
  if r then
    deal.profit, deal.discount = r.profit, r.discount
    if #others == 0 then
      return found .. (" No others listed - list at about %s (profit %s). Click Buy."):format(ns.Money(resale), ns.Money(r.profit))
    end
    return found .. (" %d other%s listed from %s - list at %s (profit %s). Click Buy."):format(
      #others, #others == 1 and "" or "s", ns.Money(others[1]), ns.Money(resale), ns.Money(r.profit))
  end
  local profit = math.floor(resale * (1 - s.ahCut) - best.buyoutAmount - (deal.relistCost or 0))
  deal.profit = profit
  return ("|cffff8040Careful:|r %d other%s listed from %s, so you'd list at %s and make only %s. Buy anyway?"):format(
    #others, #others == 1 and "" or "s", ns.Money(others[1]), ns.Money(resale), ns.Money(profit))
end

local function OnTimeout()
  timer = nil
  if Buyer.state ~= "searching" then return end
  Buyer.debug.timeouts = (Buyer.debug.timeouts or 0) + 1
  -- Results may have arrived without the event; use them if so.
  if C_AuctionHouse.HasFullItemSearchResults and C_AuctionHouse.HasFullItemSearchResults(Buyer.key) then
    return ProcessResults()
  end
  if not Buyer.resent then
    Buyer.resent = true
    return Send()
  end
  SendNext()
end

Send = function()
  CancelTimer()
  local waited = 0
  local function Go()
    if Buyer.state ~= "searching" then return end
    if not ThrottleReady() and waited < 3 then
      waited = waited + 0.25
      Buyer.debug.throttleWaits = (Buyer.debug.throttleWaits or 0) + 1
      timer = C_Timer.NewTimer(0.25, Go)
      return
    end
    local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false } }
    C_AuctionHouse.SendSearchQuery(Buyer.key, sorts, true)
    Buyer.debug.sent = (Buyer.debug.sent or 0) + 1
    timer = C_Timer.NewTimer(TIMEOUT, OnTimeout)
  end
  Go()
end

SendNext = function()
  CancelTimer()
  local key = table.remove(Buyer.tries, 1)
  if not key then
    local gone = (Buyer.debug.results or 0) > 0 or (Buyer.debug.events or 0) > 0
    Buyer.deal = nil
    if gone then
      RemoveDeal(Buyer.debug.deal)
      ns.Scanner.ListingGone(Buyer.debug.deal)
      return SetState("idle", "That auction is gone or no longer at that price.")
    end
    return SetState("idle", "The auction house didn't answer the lookup. Wait a moment and click Find again.")
  end
  Buyer.key = key
  Buyer.resent = false
  SetState("searching", "Looking up " .. (Buyer.deal.display or Buyer.deal.link or "item") .. "...")
  Send()
end

--- Forget a found auction (another row was selected).
function Buyer.CancelReady()
  Buyer.deal, Buyer.result = nil, nil
  SetState("idle")
end

function Buyer.Find(deal)
  if not deal then return end
  if Buyer.state == "searching" or Buyer.state == "buying" then return end
  Buyer.deal = deal
  Buyer.result = nil
  Buyer.debug = { deal = deal, name = deal.name or Logic.NameFromLink(deal.link) }
  -- Summary-mode deals carry the exact item key from Auctionator's scan; otherwise build
  -- one (item, item level, suffix). Then the plain item as a fallback.
  Buyer.tries = {
    deal.itemKey or C_AuctionHouse.MakeItemKey(deal.itemID, ItemLevel(deal.link), deal.suffixID or 0),
    C_AuctionHouse.MakeItemKey(deal.itemID),
  }
  SendNext()
end

local function OnSearchResults(itemKey)
  if Buyer.state ~= "searching" or not Buyer.key then return end
  if not itemKey or itemKey.itemID ~= Buyer.key.itemID then return end
  Buyer.debug.events = (Buyer.debug.events or 0) + 1
  ProcessResults()
end
ns.On("ITEM_SEARCH_RESULTS_UPDATED", OnSearchResults)
ns.On("ITEM_SEARCH_RESULTS_ADDED", OnSearchResults)

function Buyer.Debug()
  local d = Buyer.debug or {}
  ns.Print(("Buy lookup: state %s, item %s, requests sent %d, throttle waits %d, timeouts %d, replies %d, results %d%s"):format(
    Buyer.state, tostring(d.name), d.sent or 0, d.throttleWaits or 0, d.timeouts or 0, d.events or 0, d.results or 0,
    d.firstName and (", first result named " .. d.firstName) or ""))
  if d.buyEvents then
    ns.Print("While buying:", #d.buyEvents > 0 and table.concat(d.buyEvents, "; ") or "no auction house events or messages at all")
  end
end

-- Buying. A purchase only counts once your gold actually drops by the price (or the game
-- confirms that exact auction); a reply on screen that isn't from us proves nothing. Every
-- auction-house event, error and system message seen while buying is kept for /ssn debug.
local BUY_TIMEOUT = 8

local function Note(what)
  if not Buyer.buyStarted or GetTime() - Buyer.buyStarted > 15 then return end
  local list = Buyer.debug.buyEvents
  if list and #list < 20 then list[#list + 1] = what end
end

-- Shows why buying failed, but keeps watching your gold until the timeout in case the
-- message was about something else and the purchase went through after all.
local function Fail(message)
  if Buyer.state ~= "buying" then return end
  SetState("ready", message)
end

--- Must be called from a button click (hardware event). Reads nothing another addon
--- created until the purchase has been placed (see "Taint" above).
function Buyer.Buy()
  local auctionID, price = (readyStore:GetText() or ""):match("^(%d+):(%d+)$")
  if not auctionID then return end
  auctionID, price = tonumber(auctionID), tonumber(price)
  local maxBuyout = ns.settings.maxBuyout
  if maxBuyout > 0 and price > maxBuyout then
    return SetState("idle", "Above your max buyout - not buying.")
  end
  local money = GetMoney()
  if money < price then
    return SetState("ready", "Not enough gold.")
  end
  C_AuctionHouse.PlaceBid(auctionID, price)

  -- Placed. From here on, reading anything is fine.
  ClearReady()
  Buyer.pending = { deal = Buyer.deal, result = Buyer.result, moneyBefore = money,
    auctionID = auctionID, price = price }
  Buyer.buyStarted = GetTime()
  Buyer.debug.buyEvents = {}
  SetState("buying", "Buying...")
  local pending = Buyer.pending
  C_Timer.After(BUY_TIMEOUT, function()
    if Buyer.pending ~= pending then return end -- already settled
    if pending.moneyBefore - GetMoney() >= pending.price then return Buyer.OnBought() end
    Buyer.pending = nil
    if Buyer.state == "buying" then
      SetState("idle", "The purchase didn't go through - no gold was taken. Click Find to check the auction again.")
    end
  end)
end

function Buyer.OnBought()
  local p = Buyer.pending
  if not p then return end
  Buyer.pending = nil
  table.insert(ns.db.purchases, {
    time = GetServerTime(),
    link = p.result.itemLink or p.deal.link,
    price = p.result.buyoutAmount,
    name = p.deal.name,
    value = p.deal.value,
    resale = p.deal.resale,
    expectedProfit = math.floor((p.deal.resale or p.deal.value) * (1 - ns.settings.ahCut) * (p.deal.count or 1)
      - p.result.buyoutAmount - (p.deal.relistCost or 0)),
  })
  while #ns.db.purchases > 500 do table.remove(ns.db.purchases, 1) end
  RemoveDeal(p.deal)
  ns.Scanner.ListingGone(p.deal, p.deal.otherPrices)
  Buyer.deal, Buyer.result = nil, nil
  SetState("idle", "Bought " .. (p.result.itemLink or p.deal.display or "item") .. " for "
    .. ns.Money(p.result.buyoutAmount) .. " - it will arrive in your mailbox.")
end

ns.On("PLAYER_MONEY", function()
  local p = Buyer.pending
  if p and p.moneyBefore - GetMoney() >= p.price then
    Note("gold taken")
    Buyer.OnBought()
  end
end)

ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  Note("purchase completed " .. tostring(auctionID))
  if Buyer.pending and Buyer.pending.auctionID == auctionID then Buyer.OnBought() end
end)

ns.On("AUCTION_HOUSE_SHOW_NOTIFICATION", function(notification)
  Note("notification " .. tostring(notification))
end)

ns.On("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(notification, text)
  Note("notification " .. tostring(notification) .. " " .. tostring(text))
end)

ns.On("AUCTION_HOUSE_SHOW_ERROR", function(errorCode)
  Note("AH error " .. tostring(errorCode))
  Fail("The auction house refused the purchase (error " .. tostring(errorCode) .. ") - it may have sold already.")
end)

ns.On("UI_ERROR_MESSAGE", function(_, message)
  Note("error: " .. tostring(message))
  Fail("The game said: " .. tostring(message))
end)

ns.On("CHAT_MSG_SYSTEM", function(message)
  Note("system: " .. tostring(message))
end)

-- The game blocks some actions for addons; if buying is one, say so.
local function OnBlocked(addon, func)
  Note("blocked " .. tostring(addon) .. " " .. tostring(func))
  if addon == ns.name then
    Fail("The game blocked Suffix Sniper from buying (" .. tostring(func) .. ").")
  end
end
ns.On("ADDON_ACTION_BLOCKED", OnBlocked)
ns.On("ADDON_ACTION_FORBIDDEN", OnBlocked)

ns.On("AUCTION_HOUSE_CLOSED", function()
  CancelTimer()
  Buyer.state, Buyer.deal, Buyer.result, Buyer.pending = "idle", nil, nil, nil
end)
