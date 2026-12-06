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
  priceMode = "history",      -- history | tsm | conservative
  tsmSource = "DBMarket",     -- any TSM custom price string
  minHistoryDays = 3,         -- days of own data before trusting it
  historyDays = 14,           -- days of own data to keep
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

ns.On("ADDON_LOADED", function(name)
  if name ~= ADDON_NAME then return end
  SuffixSniperDB = SuffixSniperDB or {}
  SuffixSniperDB.settings = SuffixSniperDB.settings or {}
  CopyDefaults(DEFAULTS, SuffixSniperDB.settings)
  SuffixSniperDB.history = SuffixSniperDB.history or {}
  SuffixSniperDB.purchases = SuffixSniperDB.purchases or {}
  ns.db = SuffixSniperDB
  ns.settings = SuffixSniperDB.settings
end)

-- Slash commands -----------------------------------------------------------

local HELP = {
  "/ssn - open the Suffix Sniper tab (at the auction house)",
  "/ssn minprofit <gold> - minimum profit per auction (now %s)",
  "/ssn discount <percent> - minimum % under value (now %d%%)",
  "/ssn maxbuy <gold> - max buyout per auction, 0 = no cap (now %s)",
  "/ssn ahcut <percent> - auction house cut, 5 or 15 (now %d%%)",
  "/ssn mode history|tsm|conservative - which price to trust (now %s)",
  "/ssn source <TSM price> - TSM price source (now %s)",
  "/ssn days <n> - days of own history needed (now %d)",
  "/ssn premium list | add <suffix> | remove <suffix>",
  "/ssn all - toggle showing non-premium suffixes too (now %s)",
  "/ssn blues - toggle including blue items (now %s)",
  "/ssn analyze - re-check the last full scan",
  "/ssn stats - purchases logged so far",
  "/ssn resethistory - clear own price history",
  "/ssn debug - show why the tab is or isn't appearing",
  "/ssn resettabs - re-learn the auction house tab order (after adding/removing AH addons)",
}

local function ShowHelp()
  local s = ns.settings
  local lines = {
    HELP[1],
    HELP[2]:format(ns.Money(s.minProfit)),
    HELP[3]:format(s.minDiscount * 100),
    HELP[4]:format(s.maxBuyout > 0 and ns.Money(s.maxBuyout) or "none"),
    HELP[5]:format(s.ahCut * 100),
    HELP[6]:format(s.priceMode),
    HELP[7]:format(s.tsmSource),
    HELP[8]:format(s.minHistoryDays),
    HELP[9],
    HELP[10]:format(s.premiumOnly and "premium only" or "all"),
    HELP[11]:format(s.qualities[3] and "on" or "off"),
    HELP[12], HELP[13], HELP[14], HELP[15], HELP[16],
  }
  for _, l in ipairs(lines) do ns.Print(l) end
end

SLASH_SUFFIXSNIPER1 = "/ssn"
SLASH_SUFFIXSNIPER2 = "/suffixsniper"
SlashCmdList.SUFFIXSNIPER = function(msg)
  local s = ns.settings
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()

  if cmd == "" then
    if ns.UI and ns.UI.Open and ns.UI.Open() then return end
    ShowHelp()
  elseif cmd == "help" then
    ShowHelp()
  elseif cmd == "minprofit" or cmd == "maxbuy" then
    local copper = Logic.ParseGold(rest)
    if not copper then return ns.Print("Give an amount, e.g. 12g or 12.5") end
    if cmd == "minprofit" then s.minProfit = copper else s.maxBuyout = copper end
    ns.Print(cmd, "set to", ns.Money(copper))
  elseif cmd == "discount" or cmd == "ahcut" then
    local pct = tonumber(rest)
    if not pct or pct < 0 or pct >= 100 then return ns.Print("Give a percent between 0 and 99") end
    if cmd == "discount" then s.minDiscount = pct / 100 else s.ahCut = pct / 100 end
    ns.Print(cmd, "set to", pct .. "%")
  elseif cmd == "mode" then
    if rest ~= "history" and rest ~= "tsm" and rest ~= "conservative" then
      return ns.Print("Mode must be history, tsm or conservative")
    end
    s.priceMode = rest
    ns.Print("Price mode set to", rest)
  elseif cmd == "source" then
    if rest == "" then return ns.Print("Give a TSM price source, e.g. DBMarket or DBRegionMarketAvg") end
    s.tsmSource = rest
    ns.Print("TSM source set to", rest)
  elseif cmd == "days" then
    local n = tonumber(rest)
    if not n or n < 1 then return ns.Print("Give a number of days") end
    s.minHistoryDays = math.floor(n)
    ns.Print("History needed set to", s.minHistoryDays, "days")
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
  elseif cmd == "all" then
    s.premiumOnly = not s.premiumOnly
    ns.Print(s.premiumOnly and "Showing premium suffixes only" or "Showing all suffixes")
  elseif cmd == "blues" then
    s.qualities[3] = not s.qualities[3] or nil
    ns.Print(s.qualities[3] and "Including blue items" or "Greens only")
  elseif cmd == "debug" then
    ns.UI.Debug()
    return
  elseif cmd == "analyze" then
    ns.Scanner.Analyze()
  elseif cmd == "stats" then
    local n, spent, expected = 0, 0, 0
    for _, p in ipairs(ns.db.purchases) do
      n = n + 1
      spent = spent + (p.price or 0)
      expected = expected + (p.expectedProfit or 0)
    end
    ns.Print(("%d purchases, %s spent, %s expected profit"):format(n, ns.Money(spent), ns.Money(expected)))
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
