-- Gets auction data to check, from three places:
--  1. Auctionator's own scans (preferred). When Auctionator finishes a full scan it hands
--     the results to anything listening on its event bus:
--       - replicate mode: every individual auction
--       - summary mode:   the cheapest auction of each item + suffix (on Forever, Auctionator
--                         keeps suffixes apart), which is the one worth sniping
--  2. The game's replicate (full scan) data, when Auctionator isn't installed.
--  3. "Analyze" re-checks the last scan with the current settings.
local _, ns = ...
local Logic = ns.Logic

local Scanner = {}
ns.Scanner = Scanner

local CHUNK = 1000
local COOLDOWN = 15 * 60  -- the server allows one replicate scan about every 15 minutes
local WAIT_TIMEOUT = 90   -- give up waiting for replicate data after this long
local QUALITY_COLOR = { [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee" }

local runToken = 0
local waitTicker
local lastScan -- { groups = ..., stats = ..., label = ... } for Analyze

local function Refresh()
  if ns.UI then ns.UI.Refresh() end
end

local function Clock(seconds)
  return ("%d:%02d"):format(seconds / 60, seconds % 60)
end
Scanner.Clock = Clock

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

--[[ Auctionator integration ----------------------------------------------------------]]

local function AuctionatorReady()
  return type(Auctionator) == "table" and type(Auctionator.EventBus) == "table"
    and type(Auctionator.State) == "table"
end

--- True when Auctionator's Full Scan runs in summary mode (no 15-minute limit).
function Scanner.UsesSummaryMode()
  if not AuctionatorReady() or not (Auctionator.Config and Auctionator.Config.Get) then return false end
  local ok, replicate = pcall(Auctionator.Config.Get, Auctionator.Config.Options.REPLICATE_SCAN)
  return ok and not replicate
end

function Scanner.ModeLabel()
  if not AuctionatorReady() then return "replicate (own)" end
  return Scanner.UsesSummaryMode() and "Auctionator, summary mode" or "Auctionator, replicate mode"
end

function Scanner.CanFullScan()
  return AuctionatorReady() or (C_AuctionHouse and C_AuctionHouse.ReplicateItems ~= nil)
end

--- Seconds until another replicate scan should be allowed (0 if now, and always 0 in
--- summary mode). Uses our own record and Auctionator's saved time of its last scan.
function Scanner.CooldownLeft()
  if Scanner.UsesSummaryMode() then return 0 end
  local last = ns.db and ns.db.lastFullScan or 0
  if AuctionatorReady() and type(Auctionator.SavedState) == "table" then
    last = math.max(last, Auctionator.SavedState.TimeOfLastReplicateScan or 0)
  end
  return math.max(0, last + COOLDOWN - GetServerTime())
end

local function StopWaiting()
  if waitTicker then waitTicker:Cancel() waitTicker = nil end
  Scanner.waitingSince = nil
end

--[[ Collecting and checking listings --------------------------------------------------]]

local function NewBatch(total)
  return { groups = {}, stats = { total = total, suffixed = 0, missing = 0 } }
end

--- Add one auction (replicate) or one cheapest-per-variant result (summary) to a batch.
--- Returns "missing" when the item's name hasn't loaded yet (so the caller can retry).
local function AddListing(batch, itemID, fullName, quality, buyout, count, extra)
  if not itemID or not buyout or buyout <= 0 or not ns.settings.qualities[quality] then return end
  local baseName = BaseName(itemID)
  if not fullName or not baseName then return "missing" end
  local suffix = Logic.ParseSuffix(fullName, baseName)
  if not suffix then return end
  batch.stats.suffixed = batch.stats.suffixed + 1
  local byItem = batch.groups[itemID] or {}
  batch.groups[itemID] = byItem
  local list = byItem[suffix] or {}
  byItem[suffix] = list
  local e = extra or {}
  e.buyout = buyout
  e.count = (count and count > 0) and count or 1
  e.name = fullName
  e.quality = quality
  list[#list + 1] = e
end

--- Remember what's listed for each item + suffix (cheapest price, how many, when), for the
--- tooltip's listing advice. Returns the variant's unit prices, sorted.
function Scanner.RecordMarket(entries)
  local prices = {}
  for i, e in ipairs(entries) do prices[i] = e.buyout / e.count end
  table.sort(prices)
  local e = entries[1]
  if e and e.name and ns.db then
    ns.db.market[e.name] = {
      lowest = math.floor(prices[1]),
      count = e.available or #prices,
      time = GetServerTime(),
    }
  end
  return prices
end

--- Market prices older than two days are dropped.
local function PruneMarket()
  local cutoff = GetServerTime() - 2 * 86400
  for name, m in pairs(ns.db.market) do
    if m.time < cutoff then ns.db.market[name] = nil end
  end
end

--[[ Summary results have no item link, and Blizzard's tooltip for a bare item key is the
     generic "items in this group may vary". Auctionator maps each Forever suffix to the
     game's bonus ID, so an item link for the exact item + suffix can be built, and its
     tooltip shows the suffix's stats. ]]
local bonusBySuffix
local function SuffixBonusIDs(suffix)
  if not bonusBySuffix then
    local U = type(Auctionator) == "table" and Auctionator.Utilities
    if type(U) ~= "table" or type(U.SuffixBonusIDs) ~= "table" or type(U.SuffixLabels) ~= "table" then return nil end
    bonusBySuffix = {}
    for bonusID, index in pairs(U.SuffixBonusIDs) do
      local label = U.SuffixLabels[index]
      if label then
        bonusBySuffix[label] = bonusBySuffix[label] or {}
        table.insert(bonusBySuffix[label], bonusID)
      end
    end
  end
  return bonusBySuffix[suffix]
end

function Scanner.PreviewLink(itemID, suffix, fullName)
  local ids = SuffixBonusIDs(suffix)
  if not ids or #ids == 0 then return nil end
  -- Several bonus IDs can share a suffix name; pick the one whose item name matches.
  for _, bonusID in ipairs(ids) do
    local link = ("item:%d::::::::::::1:%d"):format(itemID, bonusID)
    if #ids == 1 or C_Item.GetItemNameByID(link) == fullName then return link end
  end
  return ("item:%d::::::::::::1:%d"):format(itemID, ids[1])
end

local function DisplayName(e)
  if e.link then return e.link end
  return ("|c%s[%s]|r"):format(QUALITY_COLOR[e.quality] or "ffffffff", e.name)
end

--- Price history, then check every listing against its item + suffix value.
--- record: store per-variant medians in our own history (replicate data only).
local function Evaluate(batch, record, label)
  local s = ns.settings
  local groups, stats = batch.groups, batch.stats
  local today = Logic.DayNumber(GetServerTime())

  -- Store each scan once, even if it's analysed again.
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

  pcall(ns.Pricing.EnsurePremiums)
  pcall(PruneMarket)
  stats.slow, stats.atLimit = 0, 0
  local deals = {}
  for itemID, suffixes in pairs(groups) do
    local base = ns.Pricing.BasePrice(itemID)
    -- How well the plain item sells (TSM, region-wide): skip slow sellers, and charge
    -- the deposits of the listings expected to expire before it sells.
    local saleRate, soldPerDay = ns.Pricing.SaleStats(itemID)
    local sells = Logic.PassesSellThrough(saleRate, soldPerDay, s)
    local relistCost = Logic.RelistCost(ns.Pricing.Deposit(itemID), saleRate)
    for suffix, entries in pairs(suffixes) do
      local prices = Scanner.RecordMarket(entries)
      local value, source, sources = ns.Pricing.Value(itemID, suffix, entries[1].name)
      local premium, why = Logic.IsPremium(suffix, s.premiumSuffixes, value, base, s.autoPremiumRatio)
      if not premium and sources.premium and sources.premium >= s.autoPremiumRatio then
        premium, why = true, "learned"
      end
      -- How many of this exact item you already hold (unsold Suffix Sniper buys): at the
      -- max listings limit it's skipped. Below it, a set can still be bought whole (clearing
      -- the cheap listings is the point), even if that takes you past the limit.
      local held = ns.Ledger and ns.Ledger.HeldCount(entries[1].name) or 0
      local room = (s.maxHeld or 0) > 0 and (s.maxHeld - held) or math.huge
      local wanted = value and (premium or not s.premiumOnly)
      if wanted and room <= 0 then
        stats.atLimit = stats.atLimit + 1
      elseif wanted and not sells then
        stats.slow = stats.slow + #entries
      elseif wanted then
        local function AddDeal(e, r)
          r.saleRate = saleRate
          r.soldPerDay = soldPerDay
          r.relistCost = relistCost
          r.link = e.link
          r.name = e.name
          r.display = DisplayName(e)
          r.itemKey = e.itemKey
          r.entry = e -- so a bought or vanished listing can be taken out of the saved scan
          r.soldCount, r.lastSale = ns.Sales.SoldBefore(e.name)
          if not e.link then r.previewLink = Scanner.PreviewLink(itemID, suffix, e.name) end
          r.itemID = itemID
          r.held = held
          r.suffix = suffix
          r.suffixID = e.link and Logic.SuffixIDFromLink(e.link) or 0
          r.buyout = e.buyout
          r.count = e.count
          r.available = e.available
          r.owner = e.owner
          r.value = value
          r.source = source
          r.sources = sources
          r.base = base
          r.premium = premium
          r.premiumWhy = why
          deals[#deals + 1] = r
        end

        -- Every listing known (replicate scans, single items): plan which of the cheapest
        -- to buy, since buying several can leave nothing cheap to undercut.
        local allSingles = true
        for _, e in ipairs(entries) do
          if e.count ~= 1 or e.itemKey or e.available then allSingles = false break end
        end
        if allSingles then
          table.sort(entries, function(x, y) return x.buyout < y.buyout end)
          local plan = Logic.BuyPlan(prices, value, base, s, relistCost, s.maxQty)
          if plan then
            local e = entries[1]
            AddDeal(e, {
              unit = e.buyout,
              profit = plan.total,
              discount = plan.discount,
              pricedAsBase = plan.pricedAsBase,
              resale = plan.resale,
              competitorPrice = prices[plan.count + 1],
              others = #prices - plan.count,
              setCount = plan.count,
              setCost = plan.cost,
            })
          end
        else
          for _, e in ipairs(entries) do
            -- Resell just under the cheapest other listing, if that's below the value.
            local unit = e.buyout / e.count
            local competitor = Logic.LowestOther(prices, unit)
            local resale = Logic.ResalePrice(value, competitor, s.undercut)
            local r = Logic.EvaluateListing(e.buyout, e.count, resale, base, s, relistCost)
            if r then
              r.resale = resale
              r.competitorPrice = competitor
              -- Others listed: counted in replicate scans; summary scans only know the total.
              r.others = e.available and (e.available - 1) or (#prices - 1)
              AddDeal(e, r)
            end
          end
        end
      end
    end
  end
  ns.deals = deals
  if ns.UI and ns.UI.SortDeals then ns.UI.SortDeals() end
  lastScan = { batch = batch, label = label }

  Scanner.analysing = false
  ns.status = ("Done (%s): checked %d results, %d suffixed greens, %d deals found.%s%s%s"):format(
    label, stats.total, stats.suffixed, #deals,
    stats.slow > 0 and (" %d skipped as slow sellers."):format(stats.slow) or "",
    stats.atLimit > 0 and (" %d skipped: you already hold %d of them (/ssn maxlist)."):format(stats.atLimit, s.maxHeld) or "",
    stats.missing > 0 and (" %d items were still loading."):format(stats.missing) or "")
  ns.Print(ns.status)
  pcall(PlaySound, SOUNDKIT.AUCTION_WINDOW_OPEN)
  Refresh()
end

--- Run fn(i) for i = 1..n in chunks across frames, showing progress; then done().
local function InChunks(n, label, fn, done)
  runToken = runToken + 1
  local token = runToken
  local i = 1
  Scanner.analysing = true
  local function Step()
    if token ~= runToken then return end -- a newer run replaced this one
    ns.status = ("Checking %s: %d of %d (%d%%)"):format(label, i - 1, n, (i - 1) * 100 / math.max(n, 1))
    Refresh()
    local last = math.min(i + CHUNK - 1, n)
    for index = i, last do fn(index) end
    i = last + 1
    if i <= n then C_Timer.After(0, Step) else done() end
  end
  Step()
end

local function FromReplicateInfo(batch, info, link, me)
  local count, quality, buyout, owner, itemID = info[3], info[4], info[10], info[14], info[17]
  if owner == me or ns.IsMine(owner) or not link then
    if not link and itemID and quality and ns.settings.qualities[quality] then
      batch.stats.missing = batch.stats.missing + 1
    end
    return
  end
  if AddListing(batch, itemID, Logic.NameFromLink(link), quality, buyout, count, { link = link, owner = owner }) == "missing" then
    batch.stats.missing = batch.stats.missing + 1
  end
end

--- Auctionator replicate scan: a list of { replicateInfo, itemLink, timeLeft }.
local function AnalyzeAuctionatorReplicate(data)
  local batch = NewBatch(#data)
  local me = UnitName("player")
  InChunks(#data, "Auctionator's full scan", function(i)
    local e = data[i]
    if e then FromReplicateInfo(batch, e.replicateInfo or {}, e.itemLink, me) end
  end, function() Evaluate(batch, true, "Auctionator, replicate mode") end)
end

--- Auctionator summary scan: browse results { itemKey, minPrice, totalQuantity, ... }.
--- The item + suffix name comes from the item key. Right after the scan most of those
--- details haven't loaded yet (asking for them starts loading them), so results without
--- them are retried every second for up to 20 seconds before the scan is analysed.
local SUMMARY_RETRIES = 20
local function AnalyzeAuctionatorSummary(results)
  local label = "Auctionator, summary mode"
  local batch = NewBatch(#results)
  local pending = {}

  -- true when the result is dealt with (added or not relevant), false if details are missing
  local function Try(r)
    if not r or not r.itemKey or (r.totalQuantity or 0) == 0 then return true end
    local key = r.itemKey
    if key.battlePetSpeciesID and key.battlePetSpeciesID ~= 0 then return true end
    local ok, info = pcall(C_AuctionHouse.GetItemKeyInfo, key)
    if not ok or not info then return false end
    if info.isCommodity or not ns.settings.qualities[info.quality] then return true end
    return AddListing(batch, key.itemID, info.itemName, info.quality, r.minPrice, 1,
      { itemKey = key, available = r.totalQuantity }) ~= "missing"
  end

  local attempt = 0
  local function Retry()
    attempt = attempt + 1
    local still = {}
    for _, r in ipairs(pending) do
      if not Try(r) then still[#still + 1] = r end
    end
    pending = still
    if #pending == 0 or attempt >= SUMMARY_RETRIES then
      batch.stats.missing = #pending
      Evaluate(batch, false, label)
    else
      Scanner.analysing = true
      ns.status = ("Loading item details for the scan: %d left..."):format(#pending)
      Refresh()
      C_Timer.After(1, Retry)
    end
  end

  InChunks(#results, "Auctionator's summary scan", function(i)
    if not Try(results[i]) then pending[#pending + 1] = results[i] end
  end, function()
    if #pending > 0 then C_Timer.After(1, Retry) else Evaluate(batch, false, label) end
  end)
end

--- The game's replicate data, read directly (no Auctionator, or Analyze with no last scan).
local function AnalyzeReplicateData(record)
  local n = C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems() or 0
  if n == 0 then return false end
  local batch = NewBatch(n)
  local me = UnitName("player")
  InChunks(n, "full scan", function(i)
    local index = i - 1
    FromReplicateInfo(batch, { C_AuctionHouse.GetReplicateItemInfo(index) },
      C_AuctionHouse.GetReplicateItemLink(index), me)
  end, function() Evaluate(batch, record, "full scan") end)
  return true
end

--- A deal's listing was bought, or Find found it gone: take it out of the saved scan so
--- Analyze doesn't offer it again. remaining: the unit prices of the other listings of the
--- same item + suffix, if Find loaded them. A summary scan only held the cheapest listing,
--- so the next-cheapest takes its place.
function Scanner.ListingGone(deal, remaining)
  if not lastScan or not deal or not deal.entry then return end
  local byItem = lastScan.batch.groups[deal.itemID]
  local list = byItem and byItem[deal.suffix]
  if not list then return end
  for i = #list, 1, -1 do
    if list[i] == deal.entry then table.remove(list, i) end
  end
  local e = deal.entry
  -- Replicate scans: keep only what the fresh lookup still found (others bought or gone).
  if not e.itemKey and remaining then
    local left = {}
    for _, price in ipairs(remaining) do
      local k = math.floor(price)
      left[k] = (left[k] or 0) + 1
    end
    for i = #list, 1, -1 do
      local k = math.floor(list[i].buyout / list[i].count)
      if (left[k] or 0) > 0 then left[k] = left[k] - 1 else table.remove(list, i) end
    end
  end
  if e.itemKey and #list == 0 and remaining and remaining[1] then
    list[1] = { buyout = math.floor(remaining[1]), count = 1, name = e.name, quality = e.quality,
      itemKey = e.itemKey, available = #remaining }
  end
  if #list == 0 then byItem[deal.suffix] = nil end
end

--- Analyze button: re-check the last scan with the current settings.
function Scanner.Analyze()
  if lastScan then
    Evaluate(lastScan.batch, false, lastScan.label)
  elseif not AnalyzeReplicateData(false) then
    ns.status = "No scan to check yet. Run a full scan (here or in Auctionator) first."
    ns.Print(ns.status)
    Refresh()
  end
end

--[[ Starting scans --------------------------------------------------------------------]]

-- Runs whenever anything calls C_AuctionHouse.ReplicateItems().
local ourRequest = false
local function OnScanRequested()
  if Scanner.auctionatorScan then return end -- Auctionator reports its own progress
  local who = ourRequest and "Full scan requested" or "Another addon started a full scan"
  ourRequest = false
  if waitTicker then waitTicker:Cancel() end
  Scanner.waitingSince = GetTime()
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

--- Full Scan button: start Auctionator's scan the same way its own button does (so both
--- addons use one scan, in whichever mode Auctionator is set to); without Auctionator,
--- run a replicate scan ourselves.
function Scanner.FullScan()
  if Scanner.waitingSince or Scanner.auctionatorScan or Scanner.analysing then return end
  local left = Scanner.CooldownLeft()
  if left > 0 then
    ns.status = ("The server only allows a full scan about every 15 minutes. Next one in %s."):format(Clock(left))
    return Refresh()
  end
  if AuctionatorReady() then
    local ref = Scanner.UsesSummaryMode() and Auctionator.State.IncrementalScanFrameRef
      or Auctionator.State.FullScanFrameRef
    if ref and ref.InitiateScan and pcall(ref.InitiateScan, ref) then return end
  end
  if C_AuctionHouse and C_AuctionHouse.ReplicateItems then
    ourRequest = true
    C_AuctionHouse.ReplicateItems()
  end
end

--[[ Events ----------------------------------------------------------------------------]]

-- Listen to Auctionator's scans: start, progress, finished (with the results), failed.
local function HookAuctionator()
  if not AuctionatorReady() then return end
  local full = Auctionator.FullScan and Auctionator.FullScan.Events
  local summary = Auctionator.IncrementalScan and Auctionator.IncrementalScan.Events
  local mode = {}
  local names = {}
  for _, set in ipairs({ { full, "replicate" }, { summary, "summary" } }) do
    local events, label = set[1], set[2]
    if type(events) == "table" then
      for _, key in ipairs({ "ScanStart", "ScanProgress", "ScanComplete", "ScanFailed" }) do
        if events[key] then
          names[#names + 1] = events[key]
          mode[events[key]] = { label = label, kind = key }
        end
      end
    end
  end
  if #names == 0 then return end

  local listener = {}
  function listener:ReceiveEvent(eventName, ...)
    local m = mode[eventName]
    if not m then return end
    local scanName = ("Auctionator's full scan (%s mode)"):format(m.label)
    if m.kind == "ScanStart" then
      StopWaiting()
      Scanner.auctionatorScan = m.label
      ns.status = scanName .. " started..."
    elseif m.kind == "ScanProgress" then
      Scanner.auctionatorScan = m.label
      local fraction = ...
      ns.status = ("%s: %d%%"):format(scanName, (tonumber(fraction) or 0) * 100)
    elseif m.kind == "ScanFailed" then
      Scanner.auctionatorScan = nil
      ns.status = scanName .. " didn't complete (see Auctionator's message in chat)."
    elseif m.kind == "ScanComplete" then
      Scanner.auctionatorScan = nil
      local data = ...
      if type(data) == "table" then
        if m.label == "replicate" then
          ns.db.lastFullScan = GetServerTime()
          AnalyzeAuctionatorReplicate(data)
        else
          AnalyzeAuctionatorSummary(data)
        end
      end
    end
    Refresh()
  end
  local ok, err = pcall(Auctionator.EventBus.Register, Auctionator.EventBus, listener, names)
  Scanner.auctionatorHooked = ok
  if not ok then Scanner.auctionatorError = tostring(err) end
end
ns.On("PLAYER_LOGIN", function() pcall(HookAuctionator) end)

-- The game's replicate data arrived. With Auctionator listening it hands us the results
-- when it's done, so only note the cooldown; otherwise read the data ourselves. The event
-- also fires many times as item details load, so only count it once per scan.
local debounce
local lastDataTime
ns.On("REPLICATE_ITEM_LIST_UPDATE", function()
  local isNewScan = Scanner.waitingSince ~= nil or Scanner.auctionatorScan ~= nil
    or not lastDataTime or GetTime() - lastDataTime > 300
  if not isNewScan then return end
  lastDataTime = GetTime()
  ns.db.lastFullScan = GetServerTime()
  Scanner.lastDataAt = GetServerTime()
  StopWaiting()
  if Scanner.auctionatorScan then return end -- Auctionator will hand us the results
  ns.status = "Scan data received. Analysing shortly..."
  Refresh()
  if debounce then debounce:Cancel() end
  debounce = C_Timer.NewTimer(2, function()
    debounce = nil
    AnalyzeReplicateData(true)
  end)
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  if Scanner.waitingSince then
    StopWaiting()
    ns.status = "Auction house closed while waiting for scan data."
  end
end)
