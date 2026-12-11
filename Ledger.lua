-- Tracks what happens to the items you bought with Suffix Sniper after you buy them:
-- listed (your auctions up now), pending (sold, gold not in your mailbox yet), the
-- deposits paid when you post them and lost when they expire or you cancel, and the
-- profit from the ones that sold.
local _, ns = ...
local Logic = ns.Logic
local Ledger = {}
ns.Ledger = Ledger

local DURATION_HOURS = { 2, 8, 24 } -- the AH's short, medium and long durations

local function DB()
  local db = ns.db
  db.posts = db.posts or {}            -- item name -> deposits paid, oldest first
  db.lostDeposits = db.lostDeposits or {} -- { name, deposit, time }
  db.mailSeen = db.mailSeen or {}      -- expired / cancelled mails already counted
  db.ownedByChar = db.ownedByChar or {} -- character -> its auctions at its last look
  if db.owned then
    -- Before v0.1.27 there was one list, from whichever character last looked.
    if (db.owned.listed and #db.owned.listed > 0) or (db.owned.pending and #db.owned.pending > 0) then
      db.ownedByChar[ns.Me()] = db.ownedByChar[ns.Me()] or db.owned
    end
    db.owned = nil
  end
  return db
end

-- Names of everything bought with Suffix Sniper (rebuilt when a purchase is added).
local names, namesCount
function Ledger.IsSniperItem(name)
  local purchases = ns.db and ns.db.purchases or {}
  if not names or namesCount ~= #purchases then
    names, namesCount = {}, #purchases
    for _, p in ipairs(purchases) do
      local n = p.name or Logic.NameFromLink(p.link)
      if n then names[n] = true end
    end
  end
  return name and names[name] or false
end

-- Deposits: recorded when you post one of these items (from any addon or the AH itself).
local function OnPost(itemLocation, duration, quantity)
  if not ns.db then return end
  local okLink, link = pcall(C_Item.GetItemLink, itemLocation)
  local name = okLink and Logic.NameFromLink(link)
  if not name or not Ledger.IsSniperItem(name) then return end
  local ok, deposit = pcall(C_AuctionHouse.CalculateItemDeposit, itemLocation, duration, quantity or 1)
  if not ok or not deposit or deposit <= 0 then
    -- The item may already be on its way to the AH; work it out from the vendor price.
    local vendor = select(11, GetItemInfo(link))
    deposit = vendor and Logic.Deposit(vendor, DURATION_HOURS[duration] or ns.settings.listHours) or nil
  end
  if not deposit then return end
  local posts = DB().posts
  posts[name] = posts[name] or {}
  table.insert(posts[name], { deposit = deposit, time = GetServerTime(), hours = DURATION_HOURS[duration] })
  C_Timer.After(1, Ledger.Query)
end
if C_AuctionHouse and C_AuctionHouse.PostItem then
  hooksecurefunc(C_AuctionHouse, "PostItem", OnPost)
end

local function PopPost(name)
  local list = DB().posts[name]
  if not list or #list == 0 then return nil end
  local post = table.remove(list, 1)
  if #list == 0 then DB().posts[name] = nil end
  return post
end

--- A sale refunds the deposit of the listing that sold (called by Sales for each new sale).
function Ledger.OnSale(sale)
  if sale and sale.name then PopPost(sale.name) end
end

-- Expired and cancelled listings come back by mail; their deposit is gone.
local function SubjectPattern(format)
  if not format then return nil end
  return "^" .. format:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(.+)") .. "$"
end
local EXPIRED = SubjectPattern(AUCTION_EXPIRED_MAIL_SUBJECT)
local CANCELLED = SubjectPattern(AUCTION_REMOVED_MAIL_SUBJECT)

local function ReadReturns()
  if not ns.db or not GetInboxNumItems then return end
  local db = DB()
  local now = GetServerTime()
  local counts = {}
  for i = 1, GetInboxNumItems() do
    local subject, daysLeft = select(4, GetInboxHeaderInfo(i)), select(7, GetInboxHeaderInfo(i))
    local name = subject and ((EXPIRED and subject:match(EXPIRED)) or (CANCELLED and subject:match(CANCELLED)))
    if name then
      name = name:gsub(" %(%d+%)$", "") -- "Item (2)" for stacks
      if Ledger.IsSniperItem(name) then
        local returnedAt = now - math.max(0, 30 - (daysLeft or 30)) * 86400
        local key = name .. "|" .. math.floor(returnedAt / 21600)
        counts[key] = (counts[key] or 0) + 1
        if counts[key] > (db.mailSeen[key] and db.mailSeen[key].n or 0) then
          db.mailSeen[key] = { n = counts[key], time = now }
          local post = PopPost(name)
          if post then
            table.insert(db.lostDeposits, { name = name, deposit = post.deposit, time = math.floor(returnedAt),
              char = ns.Me(), hours = post.hours })
          end
        end
      end
    end
  end
  for key, seen in pairs(db.mailSeen) do
    if now - (seen.time or 0) > 45 * 86400 then db.mailSeen[key] = nil end
  end
  while #db.lostDeposits > 3000 do table.remove(db.lostDeposits, 1) end
end

-- Trades: a Suffix Sniper buy you hand over for gold counts as sold. The gold is split
-- evenly over the items you gave.
local trade
ns.On("TRADE_SHOW", function() trade = nil end)
ns.On("TRADE_ACCEPT_UPDATE", function()
  local given = {}
  for i = 1, 6 do
    local link = GetTradePlayerItemLink(i)
    if link then given[#given + 1] = Logic.NameFromLink(link) or false end
  end
  trade = { given = given, money = GetTargetTradeMoney() or 0 }
end)
ns.On("UI_INFO_MESSAGE", function(_, message)
  if message ~= ERR_TRADE_COMPLETE or not trade then return end
  local t = trade
  trade = nil
  if t.money <= 0 or #t.given == 0 then return end
  local each = t.money / #t.given
  for _, name in ipairs(t.given) do
    if name and Ledger.IsSniperItem(name) then
      ns.Sales.AddDirect(name, each, "trade")
      ns.Print(("Recorded the trade of %s for %s."):format(name, ns.Money(each)))
    end
  end
end)

-- Vendoring and disenchanting are seen in your bags: Sniper keeps a count of the Suffix
-- Sniper buys in them and looks at what changed after each update.
--   at a merchant, with your gold going up: vendored (and one that comes back was bought
--     back, so it's unsold again)
--   within a few seconds of a Disenchant cast succeeding: disenchanted, valued at the TSM
--     market value of the materials looted (or TSM's disenchant value if no loot is seen)
local merchantOpen, bagCounts, vendoredHere = false, nil, {}
-- When your gold last went up. Compared with the moment the item left your bags rather than
-- with your gold on arrival: repairing (an addon may do it the moment the merchant opens)
-- can leave you with less gold than you came with even after selling.
local lastMoney, moneyUpAt = 0, 0
local DISENCHANT = 13262
local disenchant -- { time, names = {}, value } while one is being worked out

local function CountBags()
  local counts, links = {}, {}
  if not C_Container then return counts, links end
  for bag = 0, 5 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local link = C_Container.GetContainerItemLink(bag, slot)
      local name = link and Logic.NameFromLink(link)
      if name and Ledger.IsSniperItem(name) then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        counts[name] = (counts[name] or 0) + (info and info.stackCount or 1)
        links[name] = link
      end
    end
  end
  return counts, links
end
local bagLinks = {}

local function VendorPrice(link)
  local vendor = link and select(11, GetItemInfo(link))
  return vendor and vendor > 0 and vendor or nil
end

local function LinkFor(name)
  if bagLinks[name] then return bagLinks[name] end
  for _, p in ipairs(ns.db.purchases or {}) do
    if (p.name or Logic.NameFromLink(p.link)) == name and p.link then return p.link end
  end
end

local function FinishDisenchant()
  local d = disenchant
  disenchant = nil
  if not d or #d.names == 0 then return end
  for _, name in ipairs(d.names) do
    local value = d.value and math.floor(d.value / #d.names)
    if not value then
      local link = LinkFor(name)
      local itemID = link and Logic.ItemIDFromLink(link)
      value = itemID and ns.Pricing.TSMPrice("Destroy", "i:" .. itemID)
    end
    if value and value > 0 then
      ns.Sales.AddDirect(name, value, "disenchant")
      ns.Print(("Recorded disenchanting %s: materials worth about %s."):format(name, ns.Money(value)))
    end
  end
end

local function IsDisenchant(spellID)
  if spellID == DISENCHANT then return true end
  if not C_Spell or not C_Spell.GetSpellName then return false end
  local ok, name = pcall(C_Spell.GetSpellName, spellID)
  local okDE, deName = pcall(C_Spell.GetSpellName, DISENCHANT)
  return ok and okDE and name and deName and name == deName
end

ns.On("PLAYER_LOGIN", function() C_Timer.After(3, function() bagCounts, bagLinks = CountBags() end) end)
ns.On("MERCHANT_SHOW", function()
  merchantOpen, vendoredHere = true, {}
  bagCounts, bagLinks = CountBags()
  lastMoney = GetMoney()
end)
ns.On("PLAYER_MONEY", function()
  local money = GetMoney()
  if money > lastMoney then moneyUpAt = GetTime() end
  lastMoney = money
end)
ns.On("MERCHANT_CLOSED", function() merchantOpen = false end)

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
  if unit ~= "player" or not IsDisenchant(spellID) then return end
  if disenchant then FinishDisenchant() end
  local d = { time = GetTime(), names = {} }
  disenchant = d
  C_Timer.After(6, function() if disenchant == d then FinishDisenchant() end end)
end)

ns.On("LOOT_READY", function()
  if not disenchant or disenchant.value then return end
  local total, any = 0, false
  for i = 1, (GetNumLootItems and GetNumLootItems() or 0) do
    local link = GetLootSlotLink(i)
    local _, _, quantity = GetLootSlotInfo(i)
    local itemID = link and Logic.ItemIDFromLink(link)
    if itemID then
      local each = ns.Pricing.TSMPrice("DBMarket", "i:" .. itemID) or ns.Pricing.TSMPrice("DBMinBuyout", "i:" .. itemID)
      if each then total, any = total + each * (quantity or 1), true end
    end
  end
  if any then disenchant.value = math.floor(total) end
  if #disenchant.names > 0 then FinishDisenchant() end
end)

ns.On("BAG_UPDATE_DELAYED", function()
  if not ns.db then return end
  local now, links = CountBags()
  local before = bagCounts
  bagCounts = now
  for name, link in pairs(links) do bagLinks[name] = link end
  if not before then return end
  local goneAt = GetTime()

  for name, had in pairs(before) do
    local gone = had - (now[name] or 0)
    if gone > 0 then
      local price = VendorPrice(LinkFor(name))
      if merchantOpen and price then
        -- Sold if your gold goes up around now (the gold and the bags can update in either
        -- order, so look again a moment later).
        local function Record()
          if math.abs(moneyUpAt - goneAt) > 3 then return false end
          for _ = 1, gone do
            ns.Sales.AddDirect(name, price, "vendor")
            vendoredHere[name] = (vendoredHere[name] or 0) + 1
          end
          ns.Print(("Recorded vendoring %s for %s."):format(name, ns.Money(price * gone)))
          return true
        end
        if not Record() then C_Timer.After(1, Record) end
      elseif disenchant and GetTime() - disenchant.time < 6 then
        for _ = 1, gone do table.insert(disenchant.names, name) end
        if disenchant.value then FinishDisenchant() end
      end
    end
  end
  if merchantOpen then
    for name, have in pairs(now) do
      local back = have - (before[name] or 0)
      while back > 0 and (vendoredHere[name] or 0) > 0 do
        ns.Sales.RemoveLatest(name, "vendor")
        vendoredHere[name] = vendoredHere[name] - 1
        back = back - 1
        ns.Print(("Bought back %s: no longer counted as vendored."):format(name))
      end
    end
  end
end)

local mailTimer
ns.On("MAIL_INBOX_UPDATE", function()
  if mailTimer then mailTimer:Cancel() end
  mailTimer = C_Timer.NewTimer(1.5, function()
    mailTimer = nil
    ReadReturns()
  end)
end)

-- Your auctions: asked for when the AH opens and after you post; the answer arrives as
-- OWNED_AUCTIONS_UPDATED.
local lastQuery = 0
function Ledger.Query()
  if not C_AuctionHouse or not C_AuctionHouse.QueryOwnedAuctions then return end
  if ns.Buyer and (ns.Buyer.state == "searching" or ns.Buyer.state == "buying") then
    return C_Timer.After(3, Ledger.Query)
  end
  if GetTime() - lastQuery < 2 then return end
  lastQuery = GetTime()
  pcall(C_AuctionHouse.QueryOwnedAuctions, {})
end

local function UpdateOwned()
  if not ns.db or not C_AuctionHouse.GetNumOwnedAuctions then return end
  local listed, pending = {}, {}
  local sold = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1
  local cut = 1 - (ns.settings.ahCut or 0.05)
  for i = 1, C_AuctionHouse.GetNumOwnedAuctions() or 0 do
    local info = C_AuctionHouse.GetOwnedAuctionInfo(i)
    local name = info and Logic.NameFromLink(info.itemLink)
    if name and Ledger.IsSniperItem(name) then
      local price = info.buyoutAmount or info.bidAmount or 0
      if info.status == sold then
        table.insert(pending, { name = name, link = info.itemLink, amount = math.floor(price * cut), char = ns.Me() })
        -- Record the sale now, rather than relying on reading its mail later.
        local db = DB()
        db.soldSeen = db.soldSeen or {}
        if info.auctionID and not db.soldSeen[info.auctionID] then
          db.soldSeen[info.auctionID] = GetServerTime()
          local sale = ns.Sales.AddDirect(name, price, "ah", price - math.floor(price * cut))
          Ledger.OnSale(sale)
        end
      else
        table.insert(listed, { name = name, link = info.itemLink, amount = price, timeLeft = info.timeLeftSeconds,
          char = ns.Me() })
      end
    end
  end
  local db = DB()
  db.ownedByChar[ns.Me()] = { listed = listed, pending = pending, time = GetServerTime() }
  for id, seen in pairs(db.soldSeen or {}) do
    if GetServerTime() - seen > 45 * 86400 then db.soldSeen[id] = nil end
  end
end

ns.On("OWNED_AUCTIONS_UPDATED", UpdateOwned)
ns.On("AUCTION_HOUSE_SHOW", function() C_Timer.After(1.5, Ledger.Query) end)
ns.On("AUCTION_HOUSE_AUCTION_CREATED", function() C_Timer.After(1, Ledger.Query) end)
ns.On("AUCTION_CANCELED", function() C_Timer.After(1, Ledger.Query) end)

--- Listed and pending: count, total and the items, as of the last look at your auctions.
--- An item name only counts as many times as you hold unsold Suffix Sniper buys of it;
--- copies beyond that (looted, bought another way) are counted in .extra instead.
--- All your characters' auctions, each as of that character's last look: listed, pending,
--- and when each character last looked ({ [character] = time }).
local function AllOwned()
  local owned = { listed = {}, pending = {} }
  local times = {}
  for char, o in pairs(ns.db and DB().ownedByChar or {}) do
    times[char] = o.time
    for _, a in ipairs(o.listed or {}) do
      a.char = a.char or char
      owned.listed[#owned.listed + 1] = a
    end
    for _, a in ipairs(o.pending or {}) do
      a.char = a.char or char
      owned.pending[#owned.pending + 1] = a
    end
  end
  return owned, times
end

function Ledger.Owned()
  local owned, times = AllOwned()
  local st = Ledger.Stats()
  local allowed = {}
  for name, n in pairs(st and st.heldByName or {}) do allowed[name] = n end
  local function Take(list)
    local items, total, extra = {}, 0, 0
    for _, a in ipairs(list or {}) do
      if (allowed[a.name] or 0) > 0 then
        allowed[a.name] = allowed[a.name] - 1
        items[#items + 1] = a
        total = total + (a.amount or 0)
      else
        extra = extra + 1
      end
    end
    return { count = #items, total = total, items = items, extra = extra }
  end
  -- Sold ones are already counted as sales (not held), so they aren't capped.
  local pending = { count = 0, total = 0, items = {}, extra = 0 }
  for _, a in ipairs(owned.pending or {}) do
    pending.count = pending.count + 1
    pending.total = pending.total + (a.amount or 0)
    pending.items[#pending.items + 1] = a
  end
  local listed = Take(owned.listed)
  return listed, pending, times
end

--- Worst case for what you hold: what it would fetch sold to a vendor, disenchanted (at
--- TSM's disenchant value), and taking the better of the two for each item. missing:
--- items whose prices aren't known yet (item info still loading, or no TSM).
local liqCache, liqKey
function Ledger.Liquidation()
  local st = Ledger.Stats()
  if not st then return nil end
  local key = st.heldCount .. "|" .. st.heldCost
  if liqCache and liqKey == key and liqCache.missing == 0 then return liqCache end
  -- A link for each item name: from its purchases, else your listings.
  local links = {}
  for _, p in ipairs(ns.db.purchases or {}) do
    local name = p.name or Logic.NameFromLink(p.link)
    if name and p.link and not links[name] then links[name] = p.link end
  end
  local owned = select(1, Ledger.Owned())
  for _, a in ipairs(owned.items or {}) do
    if a.name and a.link and not links[a.name] then links[a.name] = a.link end
  end
  local out = { vendor = 0, disenchant = 0, best = 0, missing = 0, deKnown = 0 }
  for name, n in pairs(st.heldByName) do
    local itemID = links[name] and Logic.ItemIDFromLink(links[name])
    local vendor = itemID and select(11, GetItemInfo(itemID))
    local de = itemID and ns.Pricing.TSMPrice("Destroy", "i:" .. itemID)
    if not vendor then out.missing = out.missing + n end
    if de then out.deKnown = out.deKnown + n end
    vendor, de = vendor or 0, de or 0
    out.vendor = out.vendor + vendor * n
    out.disenchant = out.disenchant + de * n
    out.best = out.best + math.max(vendor, de) * n
  end
  liqCache, liqKey = out, key
  return out
end

--- How many of this exact item (name with suffix) you hold: unsold Suffix Sniper buys.
function Ledger.HeldCount(name)
  local st = Ledger.Stats()
  return st and name and st.heldByName[name] or 0
end

--- The average you paid for the ones of this item you hold (unsold Suffix Sniper buys),
--- and how many that is; nil if you hold none.
function Ledger.CostOf(name)
  local st = Ledger.Stats()
  if not st or not st.avgCost[name] then return nil end
  return st.avgCost[name], st.heldByName[name]
end

--- Prints every item name where your unsold Suffix Sniper buys and your listed auctions
--- (from the last look) disagree.
function Ledger.PrintMismatches()
  local st = Ledger.Stats()
  local owned = AllOwned()
  local onAH = {}
  for _, a in ipairs(owned.listed or {}) do onAH[a.name] = (onAH[a.name] or 0) + 1 end
  local held = st and st.heldByName or {}
  local all = {}
  for name in pairs(held) do all[name] = true end
  for name in pairs(onAH) do all[name] = true end
  local rows = {}
  for name in pairs(all) do
    if (held[name] or 0) ~= (onAH[name] or 0) then rows[#rows + 1] = name end
  end
  table.sort(rows)
  if #rows == 0 then return ns.Print("Every unsold Suffix Sniper buy is on the AH, and nothing else with those names is.") end
  ns.Print(("%d item names don't match (bought and unsold / listed now):"):format(#rows))
  for _, name in ipairs(rows) do
    local times = {}
    for _, p in ipairs(ns.db.purchases or {}) do
      if (p.name or Logic.NameFromLink(p.link)) == name then times[#times + 1] = date("%b %d %H:%M", p.time) end
    end
    ns.Print(("  %s: %d / %d  (bought %s)"):format(name, held[name] or 0, onAH[name] or 0,
      #times > 0 and table.concat(times, ", ") or "never"))
  end
end

-- Profit for today, the last 7 days and all time; recomputed when anything changes.
local cached, cacheKey
function Ledger.Stats()
  if not ns.db then return nil end
  local db = DB()
  local purchases, sales, lost = db.purchases or {}, db.sales or {}, db.lostDeposits
  -- Sales seen on your auction list but whose mail hasn't come yet are pending (for up to
  -- a few hours, in case the mail was read some way Suffix Sniper didn't see).
  local now = GetServerTime()
  local pendingCount = 0
  for _, sale in ipairs(sales) do
    if sale.via == "ah" and not sale.mailed and now - (sale.time or 0) < 3 * 3600 then pendingCount = pendingCount + 1 end
  end
  local key = #purchases .. "|" .. #sales .. "|" .. #lost .. "|" .. pendingCount .. "|" .. date("%Y%m%d")
  if cached and cacheKey == key then return cached end
  local list = {}
  for i, p in ipairs(purchases) do
    list[i] = { name = p.name or Logic.NameFromLink(p.link), price = p.price, time = p.time }
  end
  local counted = {}
  for i, sale in ipairs(sales) do
    counted[i] = sale.via == "ah" and not sale.mailed and now - (sale.time or 0) < 3 * 3600
      and setmetatable({ pending = true }, { __index = sale }) or sale
  end
  local t = date("*t", now)
  local midnight = now - (t.hour * 3600 + t.min * 60 + t.sec)
  local totals, heldCount, heldCost, heldByName, avgCost =
    Logic.LedgerStats(list, counted, lost, { midnight, now - 7 * 86400, 0 })
  -- Days you've been at it: calendar days from your first Suffix Sniper buy to today.
  local first
  for _, p in ipairs(purchases) do
    -- Ones added by hand (/ssn bought) are dated a day back, so they don't count here.
    if p.time and not p.manual and (not first or p.time < first) then first = p.time end
  end
  local days = 1
  if first then
    local f = date("*t", first)
    local firstMidnight = first - (f.hour * 3600 + f.min * 60 + f.sec)
    days = math.max(1, math.floor((midnight - firstMidnight) / 86400 + 0.5) + 1)
  end
  -- Profit for each of the last 30 calendar days (today last), or since you started if
  -- that's sooner: the difference between running totals from one midnight to the next.
  local span = math.min(30, days)
  local starts = {}
  for k = 0, span - 1 do starts[k + 1] = midnight - (span - 1 - k) * 86400 end
  local running = Logic.LedgerStats(list, counted, lost, starts)
  local daily = {}
  for k = 1, span do
    daily[k] = { start = starts[k], profit = running[k].profit - (running[k + 1] and running[k + 1].profit or 0) }
  end
  cached = { today = totals[1], week = totals[2], all = totals[3], heldCount = heldCount, heldCost = heldCost,
    heldByName = heldByName, avgCost = avgCost, days = days, daily = daily }
  cacheKey = key
  return cached
end
