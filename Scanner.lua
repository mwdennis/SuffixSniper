-- Reads full-scan (replicate) data. Auctionator's "Full Scan" button and our own both call
-- C_AuctionHouse.ReplicateItems(); whichever runs it, the results stay readable afterwards,
-- so Suffix Sniper analyses them without scanning twice.
local _, ns = ...
local Logic = ns.Logic

local Scanner = {}
ns.Scanner = Scanner

local CHUNK = 1000
local runToken = 0

local function BaseName(itemID)
  local name
  if C_Item and C_Item.GetItemNameByID then
    name = C_Item.GetItemNameByID(itemID)
  end
  if not name and GetItemInfo then
    name = GetItemInfo(itemID)
  end
  if not name and C_Item and C_Item.RequestLoadItemDataByID then
    C_Item.RequestLoadItemDataByID(itemID)
  end
  return name
end

function Scanner.CanFullScan()
  return C_AuctionHouse and C_AuctionHouse.ReplicateItems ~= nil
end

local COOLDOWN = 15 * 60 -- the server allows one full scan about every 15 minutes
local WAIT_TIMEOUT = 90   -- give up waiting for the data after this long
local waitTicker

local function Refresh()
  if ns.UI then ns.UI.Refresh() end
end

--- Seconds until another full scan should be allowed (0 if now). Counts scans whoever
--- started them (Auctionator's too), since we record every scan whose data arrives.
function Scanner.CooldownLeft()
  local last = ns.db and ns.db.lastFullScan
  if not last then return 0 end
  return math.max(0, last + COOLDOWN - GetServerTime())
end

local function Clock(seconds)
  return ("%d:%02d"):format(seconds / 60, seconds % 60)
end
Scanner.Clock = Clock

local function StopWaiting()
  if waitTicker then waitTicker:Cancel() waitTicker = nil end
  Scanner.waitingSince = nil
end

-- Runs whenever anything calls C_AuctionHouse.ReplicateItems() - our button, or
-- Auctionator (its manual Full Scan or its automatic one). From here we wait for the data.
local ourRequest = false
local function OnScanRequested()
  local who = ourRequest and "Full scan requested" or "Auctionator (or another addon) started a full scan"
  ourRequest = false
  if waitTicker then waitTicker:Cancel() end
  Scanner.waitingSince = GetTime()
  Scanner.requestedBy = who
  ns.status = who .. " - waiting for the server's data..."
  waitTicker = C_Timer.NewTicker(1, function()
    local waited = math.floor(GetTime() - Scanner.waitingSince)
    if waited >= WAIT_TIMEOUT then
      StopWaiting()
      ns.status = "No scan data came back. Usually that means a full scan ran in the last 15 minutes (the limit is per account) - try again later."
      ns.Print(ns.status)
    else
      ns.status = ("%s - waiting for the server's data... %ds"):format(who, waited)
    end
    Refresh()
  end)
  Refresh()
end
if C_AuctionHouse and C_AuctionHouse.ReplicateItems then
  hooksecurefunc(C_AuctionHouse, "ReplicateItems", OnScanRequested)
end

function Scanner.FullScan()
  if not Scanner.CanFullScan() or Scanner.waitingSince then return end
  local left = Scanner.CooldownLeft()
  if left > 0 then
    ns.status = ("The server only allows a full scan about every 15 minutes. Next one in %s."):format(Clock(left))
    return Refresh()
  end
  ourRequest = true
  C_AuctionHouse.ReplicateItems()
end

local function Finish(groups, stats, record)
  local s = ns.settings
  local today = Logic.DayNumber(GetServerTime())

  -- Store each scan once, even if the scan event fires again for the same data.
  local now = GetServerTime()
  if record and now - (ns.db.lastRecord or 0) < 600 then record = false end
  if record then
    ns.db.lastRecord = now
    for itemID, suffixes in pairs(groups) do
      for suffix, entries in pairs(suffixes) do
        local units = {}
        for i, e in ipairs(entries) do units[i] = e.buyout / e.count end
        ns.Pricing.RecordScan(itemID, suffix, today, Logic.Median(units))
      end
    end
    ns.Pricing.Prune(today)
  end

  local deals = {}
  for itemID, suffixes in pairs(groups) do
    local base = ns.Pricing.BasePrice(itemID)
    for suffix, entries in pairs(suffixes) do
      local value, source, sources = ns.Pricing.Value(entries[1].link, itemID, suffix)
      local premium, why = Logic.IsPremium(suffix, s.premiumSuffixes,
        sources.history or value, base, s.autoPremiumRatio)
      if value and (premium or not s.premiumOnly) then
        for _, e in ipairs(entries) do
          local r = Logic.EvaluateListing(e.buyout, e.count, value, base, s)
          if r then
            r.link = e.link
            r.itemID = itemID
            r.suffix = suffix
            r.suffixID = Logic.SuffixIDFromLink(e.link)
            r.buyout = e.buyout
            r.count = e.count
            r.owner = e.owner
            r.value = value
            r.source = source
            r.sources = sources
            r.base = base
            r.premium = premium
            r.premiumWhy = why
            deals[#deals + 1] = r
          end
        end
      end
    end
  end
  table.sort(deals, function(a, b) return a.profit > b.profit end)
  ns.deals = deals

  Scanner.analysing = false
  ns.status = ("Done: checked %d auctions (%d suffixed items), %d deals found.%s"):format(
    stats.total, stats.suffixed, #deals,
    stats.missing > 0 and (" %d items still loading - press Analyze again in a moment."):format(stats.missing) or "")
  ns.Print(ns.status)
  pcall(PlaySound, SOUNDKIT.AUCTION_WINDOW_OPEN)
  Refresh()
end

--- Walk the replicate list in chunks so the game doesn't freeze on big auction houses.
--- record = true stores this scan in the price history (only once per scan).
function Scanner.Analyze(record)
  if not (C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems) then return end
  local n = C_AuctionHouse.GetNumReplicateItems() or 0
  if n == 0 then
    ns.status = "No full scan data yet. Run a full scan (here or in Auctionator) first."
    ns.Print(ns.status)
    if ns.UI then ns.UI.Refresh() end
    return
  end

  runToken = runToken + 1
  local token = runToken
  local groups = {}
  local stats = { total = n, suffixed = 0, missing = 0 }
  local me = UnitName("player")
  local qualities = ns.settings.qualities
  local i = 0

  Scanner.analysing = true
  ns.status = ("Analysing %d auctions... 0%%"):format(n)
  Refresh()

  local function Step()
    if token ~= runToken then return end -- a newer run replaced this one
    ns.status = ("Analysing %d auctions... %d%%"):format(n, i * 100 / n)
    Refresh()
    local last = math.min(i + CHUNK, n) - 1
    for index = i, last do
      local info = { C_AuctionHouse.GetReplicateItemInfo(index) }
      local count, quality, buyout = info[3], info[4], info[10]
      local owner, itemID = info[14], info[17]
      if itemID and buyout and buyout > 0 and qualities[quality] and owner ~= me then
        local link = C_AuctionHouse.GetReplicateItemLink(index)
        local baseName = BaseName(itemID)
        if not link or not baseName then
          stats.missing = stats.missing + 1
        else
          local suffix = Logic.ParseSuffix(Logic.NameFromLink(link), baseName)
          if suffix then
            stats.suffixed = stats.suffixed + 1
            groups[itemID] = groups[itemID] or {}
            local list = groups[itemID][suffix] or {}
            groups[itemID][suffix] = list
            list[#list + 1] = { buyout = buyout, count = (count and count > 0) and count or 1, link = link, owner = owner }
          end
        end
      end
    end
    i = last + 1
    if i < n then
      C_Timer.After(0, Step)
    else
      Finish(groups, stats, record)
    end
  end
  Step()
end

-- Fires when a full scan's data is ready, whether Auctionator or we started it.
-- This event fires once when a full scan's data arrives, and then again many times as
-- item details load (including while we read them). Only treat it as a new scan when one
-- was requested, or when no scan data has arrived in the last 5 minutes.
local debounce
local lastDataTime -- GetTime() when the current scan's data arrived
ns.On("REPLICATE_ITEM_LIST_UPDATE", function()
  local isNewScan = Scanner.waitingSince ~= nil or not lastDataTime or GetTime() - lastDataTime > 300
  if not isNewScan then return end
  lastDataTime = GetTime()
  -- Data arrived: this also starts the server's cooldown, whoever asked for the scan.
  ns.db.lastFullScan = GetServerTime()
  Scanner.lastDataAt = GetServerTime()
  StopWaiting()
  local n = C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems() or 0
  ns.status = ("Scan data received (%d auctions). Analysing shortly..."):format(n)
  Refresh()
  if debounce then debounce:Cancel() end
  debounce = C_Timer.NewTimer(2, function()
    debounce = nil
    Scanner.Analyze(true)
  end)
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  if Scanner.waitingSince then
    StopWaiting()
    ns.status = "Auction house closed while waiting for scan data."
  end
end)

-- If the game still holds data from an earlier full scan when the auction house opens,
-- say so, since Analyze can check it without waiting for a new scan.
ns.On("AUCTION_HOUSE_SHOW", function()
  C_Timer.After(1, function()
    if Scanner.waitingSince or Scanner.analysing then return end
    local n = C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems() or 0
    if n > 0 then
      ns.status = ("Data from an earlier full scan is still loaded (%d auctions) - click Analyze to check it."):format(n)
      Refresh()
    end
  end)
end)
