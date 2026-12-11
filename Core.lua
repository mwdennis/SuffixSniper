local ADDON_NAME, ns = ...
local Logic = ns.Logic

ns.name = ADDON_NAME
ns.deals = {}

local DEFAULTS = {
  minProfit = 5 * 10000,      -- copper, after the AH cut
  minDiscount = 0.30,         -- listing must be at least 30% under value
  maxBuyout = 500 * 10000,    -- never flag auctions above this (0 = no cap)
  ahCut = 0.05,               -- faction AH; the neutral house takes 0.15
  baseTolerance = 1.25,       -- "priced as non-premium" if <= 125% of the base price
  priceMode = "blend",        -- blend | history | model | conservative (see Logic.ChooseValue)
  tsmBaseSource = "DBRegionSaleAvg", -- TSM price for the plain item, scaled by the suffix premium
  blendDays = 0,              -- 0 = always average history with the TSM model; n = trust history alone after n days
  minHistoryDays = 3,         -- days of per-suffix history before it's used at all
  historyDays = 14,           -- days of history to use (and of own data to keep)
  minPremiumSamples = 5,      -- items needed to learn a suffix's premium
  minSaleRate = 0.20,         -- skip items whose listings sell less often than this (TSM)
  minSoldPerDay = 0.5,        -- skip items selling fewer per day than this, region-wide (TSM)
  listHours = 8,              -- your usual listing duration (2, 8 or 24 h), for deposits
  minSales = 3,               -- own sales of an item + suffix before they set its value
  undercut = 100,             -- list this far under the cheapest competing listing (copper)
  guardRatio = 2.5,           -- history above this x the TSM model is distrusted (0 = off)
  premiumPriorDays = 7,       -- how many days of an item's own data outweigh the typical premium
  tooltip = true,             -- add Suffix Sniper's price advice to item tooltips
  autoPrice = true,           -- set Auctionator's Selling tab price to the "list at" price
  markup = 0.25,              -- Selling tab: up to this much above value when nobody's cheaper
  maxQty = 3,                 -- buy up to this many of one suffix when clearing cheap listings pays
  maxHeld = 4,                -- hold at most this many of one exact item (0 = no limit)
  bagIcons = true,            -- mark items in your bags to vendor / disenchant
  trust = 10,                 -- cut-your-losses advice: listings' worth of evidence in TSM's sale rate
  autoPremiumRatio = 1.5,     -- suffix counts as premium if it sells for 1.5x the item's other suffixes
  premiumOnly = true,         -- only show premium suffixes
  qualities = { [2] = true }, -- 2 = uncommon (green), 3 = rare (blue)
  premiumSuffixes = {
    "of the Monkey", "of the Tiger", "of the Eagle", "of the Owl", "of the Bear",
    "of the Falcon", "of the Wolf", "of Healing", "of Power",
    "of Fiery Wrath", "of Shadow Wrath", "of Frozen Wrath",
  },
}

local function CopyDefaults(src, dst)
  for k, v in pairs(src) do
    if type(v) == "table" then
      if type(dst[k]) ~= "table" then dst[k] = {} ; CopyDefaults(v, dst[k]) end
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
end

function ns.Print(...)
  print("|cff33ff99Suffix Sniper|r:", ...)
end

function ns.Money(copper)
  if not copper then return "-" end
  copper = math.floor(copper + 0.5)
  if copper < 0 then return "-" .. ns.Money(-copper) end
  if GetMoneyString then return GetMoneyString(copper, true) end
  return string.format("%dg %ds %dc", copper / 10000, (copper / 100) % 100, copper % 100)
end

local events = CreateFrame("Frame")
ns.events = events
local handlers = {}

--- Register a handler for an event. Unknown events are ignored rather than erroring,
--- so a renamed event in a Forever patch doesn't break the whole addon.
function ns.On(event, fn)
  handlers[event] = handlers[event] or {}
  table.insert(handlers[event], fn)
  pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event] or {}) do
    local ok, err = pcall(fn, ...)
    if not ok then geterrorhandler()(err) end
  end
end)

-- Your characters ------------------------------------------------------------
-- Every character that loads Suffix Sniper is remembered, so all of them count as you:
-- their auctions are combined in Listed / Pending, and their listings are never treated
-- as competition (or bought).

local function Squash(realm) return (realm or ""):gsub("[%s%-']", ""):lower() end

--- This character as "Name-Realm".
function ns.Me()
  local name = UnitName("player") or "?"
  return name .. "-" .. (GetRealmName() or "")
end

--- Short name of a "Name-Realm" key, with the realm only when it isn't this one.
function ns.CharLabel(key)
  if not key then return "unknown" end
  local name, realm = key:match("^(.-)%-(.*)$")
  if not name then return key end
  if Squash(realm) == Squash(GetRealmName()) then return name end
  return name .. " (" .. realm .. ")"
end

--- True if a seller name ("Name" or "Name-Realm") is one of your characters.
function ns.IsMine(owner)
  if type(owner) ~= "string" or owner == "" or not ns.db then return false end
  if issecretvalue and issecretvalue(owner) then return false end
  local name, realm = owner:match("^([^%-]+)%-(.+)$")
  name = name or owner
  realm = Squash(realm or GetRealmName())
  for key in pairs(ns.db.chars or {}) do
    local n, r = key:match("^(.-)%-(.*)$")
    if n == name and Squash(r) == realm then return true end
  end
  return owner == UnitName("player")
end

--- True if an auction search result is yours (this character or another of yours).
function ns.IsMyListing(r)
  if not r then return false end
  if r.containsOwnerItem or r.containsAccountItem then return true end
  for _, owner in ipairs(type(r.owners) == "table" and r.owners or {}) do
    if ns.IsMine(owner) then return true end
  end
  return false
end

ns.On("ADDON_LOADED", function(name)
  if name ~= ADDON_NAME then return end
  SuffixSniperDB = SuffixSniperDB or {}
  SuffixSniperDB.settings = SuffixSniperDB.settings or {}
  CopyDefaults(DEFAULTS, SuffixSniperDB.settings)
  SuffixSniperDB.history = SuffixSniperDB.history or {}
  SuffixSniperDB.purchases = SuffixSniperDB.purchases or {}
  SuffixSniperDB.market = SuffixSniperDB.market or {}
  ns.db = SuffixSniperDB
  ns.settings = SuffixSniperDB.settings
  SuffixSniperDB.chars = SuffixSniperDB.chars or {}
  -- v0.1.8: "history" was the old default and "tsm" is now "model".
  local st = ns.settings
  if (st.version or 1) < 2 then
    if st.priceMode == "history" then st.priceMode = "blend" end
    if st.priceMode == "tsm" then st.priceMode = "model" end
    st.tsmSource = nil
    st.version = 2
  end
  -- v0.1.9: always blend by default (was: history alone after 7 days).
  if st.version < 3 then
    if st.blendDays == 7 then st.blendDays = 0 end
    st.version = 3
  end
  -- v0.1.10: real deposit rates by duration replace the flat estimate.
  if st.version < 4 then
    st.depositPct = nil
    st.version = 4
  end
end)

ns.On("PLAYER_LOGIN", function()
  if ns.db then ns.db.chars[ns.Me()] = { last = GetServerTime() } end
end)

-- Slash commands -----------------------------------------------------------

local function Pct(x) return ("%d%%"):format(x * 100 + 0.5) end

local function ShowHelp()
  local s = ns.settings
  for _, l in ipairs({
    "/ssn - open the Suffix Sniper tab (at the auction house)",
    "Deals: |cffffffff/ssn minprofit <gold>|r (now " .. ns.Money(s.minProfit) .. "), |cffffffff/ssn discount <%>|r (now " .. Pct(s.minDiscount) .. "), |cffffffff/ssn maxbuy <gold>|r (now " .. (s.maxBuyout > 0 and ns.Money(s.maxBuyout) or "none") .. "), |cffffffff/ssn ahcut <%>|r (now " .. Pct(s.ahCut) .. ")",
    "Value: |cffffffff/ssn mode <blend, history, model or conservative>|r (now " .. s.priceMode .. "), |cffffffff/ssn source <TSM price>|r (now " .. s.tsmBaseSource .. "), |cffffffff/ssn days <n>|r (now " .. s.minHistoryDays .. "), |cffffffff/ssn blenddays <n>|r (0 = always average history with the TSM model, now " .. s.blendDays .. "), |cffffffff/ssn guard <ratio>|r (distrust history above this x the model, now " .. s.guardRatio .. ")",
    "Selling speed (TSM): |cffffffff/ssn salerate <%>|r (now " .. Pct(s.minSaleRate) .. "), |cffffffff/ssn minsold <per day>|r (now " .. s.minSoldPerDay .. "), |cffffffff/ssn duration <2, 8 or 24>|r (hours you list for, sets the deposit; now " .. s.listHours .. "h) - 0 turns a check off",
    "Suffixes: |cffffffff/ssn premium list, add <suffix> or remove <suffix>|r, |cffffffff/ssn premiums [suffix]|r (learned premiums), |cffffffff/ssn all|r (now " .. (s.premiumOnly and "premium only" or "all") .. "), |cffffffff/ssn blues|r (now " .. (s.qualities[3] and "on" or "off") .. ")",
    "Reselling: |cffffffff/ssn undercut <gold>|r (now " .. ns.Money(s.undercut) .. "), |cffffffff/ssn tooltip|r (price advice on item tooltips, now " .. (s.tooltip and "on" or "off") .. "), |cffffffff/ssn autoprice|r (Auctionator Selling tab price, now " .. (s.autoPrice and "on" or "off") .. "), |cffffffff/ssn markup <%>|r (up to this above value when nobody's cheaper, now " .. Pct(s.markup) .. "), |cffffffff/ssn maxqty <n>|r (buy up to this many of one suffix when buying out the cheap listings pays, now " .. s.maxQty .. "), |cffffffff/ssn maxlist <n>|r (most of one exact item to hold, listed or in bags; at the limit it isn't suggested, 0 = no limit, now " .. (s.maxHeld > 0 and s.maxHeld or "off") .. "), |cffffffff/ssn bagicons|r (icons on bag items to vendor or disenchant, now " .. (s.bagIcons and "on" or "off") .. "), |cffffffff/ssn trust <n>|r (how many listings TSM's sale rate counts as when deciding to cut your losses; lower gives up sooner, now " .. s.trust .. ")",
    "Records: |cffffffff/ssn sales|r (recent sales), |cffffffff/ssn stats|r (purchases, sales, flips), |cffffffff/ssn sold [item] <gold>|r (record a sale made outside the AH; trades are recorded automatically), |cffffffff/ssn bought [item] <gold>|r and |cffffffff/ssn forget [item]|r (add a buy it missed, or remove one that didn't happen), |cffffffff/ssn unsold [item]|r (remove a sale recorded twice), |cffffffff/ssn vendored [item]|r and |cffffffff/ssn disenchanted [item] <gold>|r (ones you got rid of that it didn't see; selling to a merchant and disenchanting yourself are recorded automatically), |cffffffff/ssn ledger|r (buys and auctions that don't match)",
    "Other: |cffffffff/ssn analyze|r, |cffffffff/ssn debug|r, |cffffffff/ssn resettabs|r, |cffffffff/ssn resethistory|r",
  }) do ns.Print(l) end
end

local function ShowPremiums(filter)
  local P = ns.Pricing.premiums
  if not P then
    ns.Pricing.RebuildPremiums()
    return ns.Print("Suffix premiums aren't learned yet (needs Auctionator's price history) - try again in a moment.")
  end
  local list = {}
  for suffix, e in pairs(P) do
    if not filter or filter == "" or suffix:lower():find(filter:lower(), 1, true) then
      list[#list + 1] = { suffix = suffix, e = e }
    end
  end
  table.sort(list, function(a, b) return a.e.all > b.e.all end)
  if #list == 0 then return ns.Print("No learned premium matches", filter) end
  ns.Print("Suffix premiums (price vs the item's typical suffix, from Auctionator's history):")
  for i, item in ipairs(list) do
    if i > 15 and (not filter or filter == "") then
      ns.Print(("...and %d more - /ssn premiums <suffix> to look one up"):format(#list - 15))
      break
    end
    local bands = {}
    for band, ratio in pairs(item.e.bands) do bands[#bands + 1] = { band = band, ratio = ratio } end
    table.sort(bands, function(a, b) return a.band < b.band end)
    local parts = {}
    for _, b in ipairs(bands) do parts[#parts + 1] = ("ilvl %d+: x%.1f"):format(b.band, b.ratio) end
    ns.Print(("%s: x%.2f (%d items)%s"):format(item.suffix, item.e.all, item.e.n,
      #parts > 0 and (" - " .. table.concat(parts, ", ")) or ""))
  end
end

local function PercentArg(rest, max)
  local pct = tonumber((rest or ""):match("^(%d+%.?%d*)"))
  if not pct or pct < 0 or pct > (max or 99) then return nil end
  return pct / 100
end

SLASH_SUFFIXSNIPER1 = "/ssn"
SLASH_SUFFIXSNIPER2 = "/suffixsniper"

-- "[item] 3g 50s" with a shift-clicked link or the name typed in brackets.
local function ItemAndGold(rest)
  local link = rest:match("(|c.-|h|r)") or rest:match("(|H.-|h.-|h)")
  local name, after
  if link then
    name = ns.Logic.NameFromLink(link)
    after = rest:gsub(link:gsub("%p", "%%%0"), "")
  else
    name, after = rest:match("^%[(.-)%]%s*(.*)$")
  end
  return name, link, ns.Logic.ParseGold(after or "")
end

SlashCmdList.SUFFIXSNIPER = function(msg)
  local s = ns.settings
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()

  if cmd == "" then
    if ns.UI and ns.UI.Open and ns.UI.Open() then return end
    ShowHelp()
  elseif cmd == "help" then
    ShowHelp()
  elseif cmd == "minprofit" or cmd == "maxbuy" or cmd == "undercut" then
    local copper = Logic.ParseGold(rest)
    if not copper then return ns.Print("Give an amount, e.g. 12g, 12.5 or 50s") end
    local key = ({ minprofit = "minProfit", maxbuy = "maxBuyout", undercut = "undercut" })[cmd]
    s[key] = copper
    ns.Print(cmd, "set to", ns.Money(copper))
  elseif cmd == "duration" then
    local hours = tonumber(rest)
    if hours ~= 2 and hours ~= 8 and hours ~= 24 then return ns.Print("Give 2, 8 or 24 (hours)") end
    s.listHours = hours
    ns.Print(("Listing duration set to %dh: deposit is %d%% of the vendor price"):format(hours, Logic.DEPOSIT_RATES[hours] * 100))
  elseif cmd == "markup" then
    local frac = PercentArg(rest, 500)
    if not frac then return ns.Print("Give a percent, e.g. /ssn markup 25 (0 = always list at the value)") end
    s.markup = frac
    ns.Print("Selling tab markup cap set to", Pct(frac))
  elseif cmd == "discount" or cmd == "ahcut" or cmd == "salerate" then
    local frac = PercentArg(rest, 99)
    if not frac then return ns.Print("Give a percent, e.g. /ssn " .. cmd .. " 20") end
    local key = ({ discount = "minDiscount", ahcut = "ahCut", salerate = "minSaleRate" })[cmd]
    s[key] = frac
    ns.Print(cmd, "set to", Pct(frac))
  elseif cmd == "guard" then
    local n = tonumber(rest)
    if not n or n < 0 then return ns.Print("Give a ratio, e.g. /ssn guard 2.5 (0 = off)") end
    s.guardRatio = n
    ns.Print(n > 0 and ("History more than %.1fx the TSM model will be distrusted"):format(n) or "History guard off")
  elseif cmd == "trust" then
    local n = tonumber(rest)
    if not n or n < 1 then return ns.Print("Give a number of listings, e.g. /ssn trust 10 (lower = gives up sooner)") end
    s.trust = n
    ns.Print("TSM's sale rate now counts as", n, "listings of evidence for cut-your-losses advice")
  elseif cmd == "bagicons" then
    s.bagIcons = not s.bagIcons
    ns.Print("Vendor / disenchant icons on bag items:", s.bagIcons and "on" or "off")
    if ns.BagIcons then ns.BagIcons.Refresh() end
  elseif cmd == "maxlist" then
    local n = tonumber(rest)
    if not n or n < 0 or n ~= math.floor(n) then return ns.Print("Give a whole number, e.g. /ssn maxlist 4 (0 = no limit)") end
    s.maxHeld = n
    ns.Print(n == 0 and "No limit on how many of one item you hold"
      or ("Won't suggest buying an item once you hold %d of it"):format(n))
  elseif cmd == "maxqty" then
    local n = tonumber(rest)
    if not n or n < 1 or n ~= math.floor(n) then return ns.Print("Give a whole number, e.g. /ssn maxqty 3 (1 = one at a time)") end
    s.maxQty = n
    ns.Print("Will buy up to", n, "of one suffix")
  elseif cmd == "minsold" then
    local n = tonumber(rest)
    if not n or n < 0 then return ns.Print("Give a number per day, e.g. /ssn minsold 0.5 (0 = off)") end
    s.minSoldPerDay = n
    ns.Print("Minimum sold per day (region) set to", n)
  elseif cmd == "mode" then
    if rest ~= "blend" and rest ~= "history" and rest ~= "model" and rest ~= "conservative" then
      return ns.Print("Mode must be blend, history, model or conservative")
    end
    s.priceMode = rest
    ns.Print("Price mode set to", rest)
  elseif cmd == "source" then
    if rest == "" then return ns.Print("Give a TSM price source, e.g. DBRegionSaleAvg, DBRegionMarketAvg or DBMarket") end
    s.tsmBaseSource = rest
    ns.Print("TSM price for the plain item set to", rest)
  elseif cmd == "days" or cmd == "blenddays" then
    local n = tonumber(rest)
    if not n or n < (cmd == "blenddays" and 0 or 1) then return ns.Print("Give a number of days") end
    if cmd == "days" then s.minHistoryDays = math.floor(n) else s.blendDays = math.floor(n) end
    ns.Print(cmd, "set to", math.floor(n))
  elseif cmd == "premium" then
    local sub, suffix = rest:match("^(%S*)%s*(.-)$")
    sub = (sub or ""):lower()
    if sub == "add" and suffix ~= "" then
      table.insert(s.premiumSuffixes, suffix)
      ns.Print("Added", suffix)
    elseif sub == "remove" and suffix ~= "" then
      for i = #s.premiumSuffixes, 1, -1 do
        if s.premiumSuffixes[i]:lower() == suffix:lower() then table.remove(s.premiumSuffixes, i) end
      end
      ns.Print("Removed", suffix)
    else
      ns.Print("Premium suffixes:", table.concat(s.premiumSuffixes, ", "))
      ns.Print(("Also counted as premium: any suffix selling for %.1fx the item's other suffixes"):format(s.autoPremiumRatio))
    end
  elseif cmd == "premiums" then
    ShowPremiums(rest)
    return
  elseif cmd == "autoprice" then
    s.autoPrice = not s.autoPrice
    ns.Print(s.autoPrice and "Auctionator's Selling tab will use Suffix Sniper's \"list at\" price for suffixed greens"
      or "Auctionator's Selling tab keeps its own price")
  elseif cmd == "tooltip" then
    s.tooltip = not s.tooltip
    ns.Print(s.tooltip and "Item tooltips show Suffix Sniper's price advice" or "Item tooltip advice turned off")
  elseif cmd == "all" then
    s.premiumOnly = not s.premiumOnly
    ns.Print(s.premiumOnly and "Showing premium suffixes only" or "Showing all suffixes")
  elseif cmd == "blues" then
    s.qualities[3] = not s.qualities[3] or nil
    ns.Print(s.qualities[3] and "Including blue items" or "Greens only")
  elseif cmd == "debug" then
    if rest:lower() == "bar" then ns.UI.DebugBar() else ns.UI.Debug() end
    return
  elseif cmd == "analyze" then
    ns.Scanner.Analyze()
  elseif cmd == "sold" then
    -- /ssn sold [item link] 21g: a sale made outside the AH.
    local name, _, price = ItemAndGold(rest)
    if not name or not price then
      return ns.Print("Shift-click the item, then the price, e.g. /ssn sold [Shin Blade of Holy Wrath] 21g")
    end
    if not ns.Ledger.IsSniperItem(name) then
      return ns.Print(name, "wasn't bought with Suffix Sniper, so it isn't tracked.")
    end
    ns.Sales.AddDirect(name, price, "manual")
    ns.Print(("Recorded %s as sold for %s."):format(name, ns.Money(price)))
    return
  elseif cmd == "vendored" or cmd == "disenchanted" then
    -- One you got rid of that Suffix Sniper didn't see.
    local name, link, price = ItemAndGold(rest)
    if not name then
      return ns.Print(cmd == "vendored" and "Shift-click the item or type it in brackets, e.g. /ssn vendored [Rune Sword of Healing]"
        or "Add what the materials were worth, e.g. /ssn disenchanted [Rune Sword of Healing] 1g 80s")
    end
    if not ns.Ledger.IsSniperItem(name) then return ns.Print(name, "wasn't bought with Suffix Sniper, so it isn't tracked.") end
    if cmd == "vendored" and not price then
      for _, p in ipairs(ns.db.purchases or {}) do
        if not link and (p.name or ns.Logic.NameFromLink(p.link)) == name then link = p.link end
      end
      price = link and select(11, GetItemInfo(link))
      if not price or price <= 0 then return ns.Print("Couldn't find its vendor price; add it, e.g. /ssn vendored [item] 2g 59s") end
    end
    if not price then return ns.Print("Add what the materials were worth, e.g. /ssn disenchanted [item] 1g 80s") end
    ns.Sales.AddDirect(name, price, cmd == "vendored" and "vendor" or "disenchant")
    ns.Print(("Recorded %s as %s for %s."):format(name, cmd, ns.Money(price)))
    return
  elseif cmd == "unsold" then
    local name = ItemAndGold(rest)
    if not name then return ns.Print("Shift-click the item or type it in brackets, e.g. /ssn unsold [Swamp Ring of the Channeler]") end
    local sale = ns.Sales.RemoveLatest(name)
    if not sale then return ns.Print("No recorded sale of", name) end
    ns.Print(("Removed the sale of %s on %s for %s."):format(name, date("%b %d %H:%M", sale.time), ns.Money(sale.price)))
    return
  elseif cmd == "bought" or cmd == "forget" then
    local name, link, price = ItemAndGold(rest)
    if not name then
      return ns.Print(cmd == "bought" and "Shift-click the item, then what you paid, e.g. /ssn bought [Hyperion Helm of the Monkey] 3g 50s"
        or "Shift-click the item, e.g. /ssn forget [Jade Circlet of the Defender]")
    end
    if cmd == "bought" then
      if not price then return ns.Print("Add what you paid, e.g. /ssn bought [item] 3g 50s") end
      ns.db.purchases = ns.db.purchases or {}
      -- Dated a day back so it's matched ahead of sales recorded since.
      table.insert(ns.db.purchases, 1, { time = GetServerTime() - 86400, link = link, name = name, price = price,
        manual = true, char = ns.Me() })
      ns.Print(("Recorded buying %s for %s."):format(name, ns.Money(price)))
    else
      local st = ns.Ledger.Stats()
      if not st or (st.heldByName[name] or 0) == 0 then return ns.Print("No unsold Suffix Sniper buy of", name) end
      for i = #ns.db.purchases, 1, -1 do
        local p = ns.db.purchases[i]
        if (p.name or ns.Logic.NameFromLink(p.link)) == name then
          table.remove(ns.db.purchases, i)
          ns.Print(("Removed the buy of %s on %s for %s."):format(name, date("%b %d %H:%M", p.time), ns.Money(p.price)))
          break
        end
      end
    end
    return
  elseif cmd == "ledger" then
    ns.Ledger.PrintMismatches()
    return
  elseif cmd == "sales" then
    ns.Sales.PrintRecent(10)
    return
  elseif cmd == "stats" then
    ns.Sales.PrintStats()
    return
  elseif cmd == "resettabs" then
    ns.UI.ResetTabOrder()
    ns.Print("Tab order forgotten - it will be re-learned the next time the auction house opens (or /reload now)")
  elseif cmd == "resethistory" then
    wipe(ns.db.history)
    ns.Print("Price history cleared")
  else
    ShowHelp()
  end
  if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end
