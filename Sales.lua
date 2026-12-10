-- Records your own auction sales from the "Auction successful" mails. Each mail names the
-- item with its suffix ("Bandit's Cloak of the Monkey") and the sale price, so over time
-- this is real sale data per item + suffix, which nothing else (TSM included) has.
local _, ns = ...
local Logic = ns.Logic

local Sales = {}
ns.Sales = Sales

local MAX_SALES = 3000
local SALE_WINDOW = 60 * 86400 -- sales older than this don't set values
local byName -- full item name -> list of sales (built on first use)

local function DB()
  ns.db.sales = ns.db.sales or {}
  ns.db.saleKeys = ns.db.saleKeys or {}
  if not ns.db.salesDeduped then
    -- One-time cleanup: the same mail read twice in one moment made identical records.
    local seen, kept = {}, {}
    for _, sale in ipairs(ns.db.sales) do
      local key = table.concat({ sale.name or "", sale.price or 0, sale.time or 0, sale.via or "mail" }, "|")
      if not seen[key] then
        seen[key] = true
        kept[#kept + 1] = sale
      end
    end
    ns.db.sales = kept
    ns.db.salesDeduped = true
    byName = nil
  end
  return ns.db.sales, ns.db.saleKeys
end

local function Index()
  if byName then return byName end
  byName = {}
  for _, sale in ipairs((DB())) do
    byName[sale.name] = byName[sale.name] or {}
    table.insert(byName[sale.name], sale)
  end
  return byName
end

--- How many times you've sold exactly this item + suffix (any time on record), and the
--- most recent sale.
-- Vendored or disenchanted items are recorded as sales for the profit, but they aren't
-- what the item sells for, nor a sign that it sells.
local function Disposal(sale) return sale.via == "vendor" or sale.via == "disenchant" end
Sales.IsDisposal = Disposal

function Sales.SoldBefore(fullName)
  if not fullName or not ns.db then return 0, nil end
  local list = Index()[fullName]
  if not list then return 0, nil end
  local n, last = 0, nil
  for _, sale in ipairs(list) do
    if not Disposal(sale) then n, last = n + 1, sale end
  end
  return n, last
end

--- Median unit price of our recent sales of exactly this item + suffix, once there are
--- at least minSales of them. Returns value, count.
function Sales.Value(fullName)
  if not fullName or not ns.db then return nil, 0 end
  local list = Index()[fullName]
  if not list then return nil, 0 end
  local cutoff = GetServerTime() - SALE_WINDOW
  local prices = {}
  for i = #list, 1, -1 do
    local sale = list[i]
    if sale.time >= cutoff and not Disposal(sale) then prices[#prices + 1] = sale.price / (sale.count or 1) end
    if #prices >= 20 then break end
  end
  if #prices < ns.settings.minSales then return nil, #prices end
  return Logic.Median(prices), #prices
end

-- A mail only says how many days it has left, so the sale time is estimated; a sale is
-- recognised again by item, price, buyer and that estimate rounded to 6 hours (checking
-- the neighbouring 6-hour windows too, in case the estimate crosses a boundary).
local function SaleKey(name, price, buyer, bucket)
  return table.concat({ name, price, buyer or "", bucket }, "|")
end

-- A sale already recorded from your auction list (Ledger) is the same one as this mail's:
-- same item and price, within a few days. Marks it so it isn't matched twice.
local function ClaimAuctionSale(name, price, soldAt)
  for _, sale in ipairs(Index()[name] or {}) do
    if sale.via == "ah" and not sale.mailed and sale.price == price and math.abs(sale.time - soldAt) < 3 * 86400 then
      sale.mailed = true
      return true
    end
  end
  return false
end

--- Reads one mail; records it if it's an "Auction successful" mail not seen before.
--- lastChance: the mail is being taken right now, so record it even if the buyer's name
--- hasn't loaded yet (otherwise wait for it: a later read would see a different key).
local function ReadOne(i, lastChance)
  local invoiceType, itemName, buyer, bid, _, _, consignment, _, _, count = GetInboxInvoiceInfo(i)
  if invoiceType ~= "seller" or not itemName or not bid or bid <= 0 then return 0 end
  if (not buyer or buyer == "") and not lastChance then return 0 end
  local sales, keys = DB()
  local now = GetServerTime()
  local daysLeft = select(7, GetInboxHeaderInfo(i)) or 30
  local soldAt = now - math.max(0, 30 - daysLeft) * 86400
  local bucket = math.floor(soldAt / 21600)
  if keys[SaleKey(itemName, bid, buyer, bucket)] or keys[SaleKey(itemName, bid, buyer, bucket - 1)]
      or keys[SaleKey(itemName, bid, buyer, bucket + 1)] then
    return 0
  end
  keys[SaleKey(itemName, bid, buyer, bucket)] = now
  if ClaimAuctionSale(itemName, bid, soldAt) then return 0 end
  -- Read without the buyer's name a moment ago (taken just as it loaded)?
  for _, sale in ipairs(Index()[itemName] or {}) do
    if sale.via == nil and sale.price == bid and math.abs(sale.time - soldAt) <= 2 then return 0 end
  end
  local sale = { time = math.floor(soldAt), name = itemName, price = bid, char = ns.Me(),
    cut = consignment or 0, count = (count and count > 0) and count or 1 }
  table.insert(sales, sale)
  Index()[itemName] = Index()[itemName] or {}
  table.insert(Index()[itemName], sale)
  if ns.Ledger then ns.Ledger.OnSale(sale) end
  return 1
end

local function Trim()
  local sales, keys = DB()
  local now = GetServerTime()
  while #sales > MAX_SALES do table.remove(sales, 1) end
  byName = nil -- rebuild after trimming
  for key, seen in pairs(keys) do
    if now - seen > 45 * 86400 then keys[key] = nil end
  end
end

local function ReadInbox()
  if not ns.db or not GetInboxNumItems then return end
  local added = 0
  for i = 1, GetInboxNumItems() do added = added + ReadOne(i) end
  if added > 0 then
    Trim()
    ns.Print(("Recorded %d new sale%s from your mail."):format(added, added == 1 and "" or "s"))
  end
end

-- Mail addons (TSM, Postal...) can empty a mail before the inbox updates again, so each
-- mail is also read the moment something takes from it or deletes it.
local function ReadBeforeTaken(index)
  if not ns.db or type(index) ~= "number" then return end
  if ReadOne(index, true) > 0 then
    Trim()
    ns.Print("Recorded a sale from your mail.")
  end
end
for _, fn in ipairs({ "TakeInboxMoney", "AutoLootMailItem", "TakeInboxItem", "DeleteInboxItem" }) do
  if _G[fn] then hooksecurefunc(fn, ReadBeforeTaken) end
end

--- Removes the most recent sale of an item (one recorded twice). Returns it.
function Sales.RemoveLatest(name, via)
  if not ns.db or not name then return nil end
  local sales = DB()
  for i = #sales, 1, -1 do
    if sales[i].name == name and (not via or sales[i].via == via) then
      local sale = table.remove(sales, i)
      byName = nil
      return sale
    end
  end
end

--- Records a sale that didn't come through the AH (a trade, or one you enter by hand).
function Sales.AddDirect(name, price, how, cut)
  if not ns.db or not name or not price or price <= 0 then return end
  local sales = DB()
  local sale = { time = GetServerTime(), name = name, price = math.floor(price), cut = cut or 0, count = 1, via = how,
    char = ns.Me() }
  table.insert(sales, sale)
  Index()[name] = Index()[name] or {}
  table.insert(Index()[name], sale)
  while #sales > MAX_SALES do table.remove(sales, 1) end
  byName = nil
  return sale
end

ns.On("MAIL_INBOX_UPDATE", ReadInbox)

function Sales.PrintRecent(n)
  local sales = DB()
  if #sales == 0 then
    return ns.Print("No sales recorded yet. They're read from your \"Auction successful\" mails when you open your mailbox.")
  end
  ns.Print("Recent sales:")
  for i = #sales, math.max(1, #sales - n + 1), -1 do
    local sale = sales[i]
    ns.Print(("%s  %s%s  (%s)"):format(sale.name, ns.Money(sale.price),
      (sale.count or 1) > 1 and (" for " .. sale.count) or "", date("%b %d", sale.time)))
  end
end

--- Purchases and sales so far, and flips: each sale matched to the earliest earlier
--- purchase of the same item + suffix.
function Sales.PrintStats()
  local purchases, spent, expected = ns.db.purchases or {}, 0, 0
  for _, p in ipairs(purchases) do
    spent = spent + (p.price or 0)
    expected = expected + (p.expectedProfit or 0)
  end
  local sales, gross, net = DB(), 0, 0
  for _, sale in ipairs(sales) do
    gross = gross + sale.price
    net = net + sale.price - (sale.cut or 0)
  end

  local openBuys = {}
  for _, p in ipairs(purchases) do
    local name = Logic.NameFromLink(p.link)
    if name then
      openBuys[name] = openBuys[name] or {}
      table.insert(openBuys[name], p)
    end
  end
  local flips, flipProfit = 0, 0
  for _, sale in ipairs(sales) do
    local list = openBuys[sale.name]
    if list then
      for i, p in ipairs(list) do
        if (p.time or 0) <= sale.time then
          flips = flips + 1
          flipProfit = flipProfit + sale.price - (sale.cut or 0) - (p.price or 0)
          table.remove(list, i)
          break
        end
      end
    end
  end

  ns.Print(("Bought: %d items for %s (expected profit at purchase: %s)"):format(#purchases, ns.Money(spent), ns.Money(expected)))
  ns.Print(("Sold: %d items for %s (%s after the AH cut)"):format(#sales, ns.Money(gross), ns.Money(net)))
  ns.Print(("Flips (sold after buying with Suffix Sniper): %d, profit %s"):format(flips, ns.Money(flipProfit)))
end
