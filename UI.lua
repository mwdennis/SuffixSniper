-- The "Suffix Sniper" tab at the bottom of the auction house window.
local _, ns = ...

local UI = {}
ns.UI = UI

local NUM_ROWS = 16
local ROW_HEIGHT = 20
local DISPLAY_MODE = { "SuffixSniperFrame" }

local COLUMNS = {
  { key = "name",     title = "Item",   width = 250, justify = "LEFT" },
  { key = "buyout",   title = "Buyout", width = 95,  justify = "RIGHT" },
  { key = "value",    title = "Value",  width = 95,  justify = "RIGHT" },
  { key = "profit",   title = "Profit", width = 95,  justify = "RIGHT" },
  { key = "discount", title = "Under",  width = 55,  justify = "RIGHT" },
  { key = "source",   title = "Price",  width = 80,  justify = "LEFT" },
  { key = "note",     title = "Note",   width = 110, justify = "LEFT" },
}

local SOURCE_LABEL = { history = "own scans", tsm = "TSM", auctionator = "Auctionator" }

local frame, tab, rows, buttons
local offset, selected = 0, nil
local sortKey, sortDesc = "profit", true

local function SortDeals()
  local key = sortKey
  if key == "name" or key == "source" or key == "note" then key = "profit" end
  table.sort(ns.deals, function(a, b)
    if sortDesc then return (a[key] or 0) > (b[key] or 0) end
    return (a[key] or 0) < (b[key] or 0)
  end)
end

local function NoteFor(d)
  local parts = {}
  if d.pricedAsBase then parts[#parts + 1] = "|cff40ff40base price|r" end
  if d.premiumWhy == "auto" then parts[#parts + 1] = "auto-premium" end
  if (d.count or 1) > 1 then parts[#parts + 1] = "x" .. d.count end
  return table.concat(parts, ", ")
end

local function ShowRowTooltip(row)
  local d = row.deal
  if not d then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:SetHyperlink(d.link)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Suffix Sniper", 0.2, 1, 0.6)
  local s = d.sources or {}
  GameTooltip:AddDoubleLine("Own scans (this suffix)", ns.Money(s.history), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("TSM " .. ns.settings.tsmSource, ns.Money(s.tsm), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Auctionator", ns.Money(s.auctionator), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Other suffixes of this item", ns.Money(d.base), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Seller", d.owner or "?", 1, 1, 1, 1, 1, 1)
  GameTooltip:Show()
end

local function CreateRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, -58 - (index - 1) * ROW_HEIGHT)
  local total = 0
  for _, col in ipairs(COLUMNS) do total = total + col.width end
  row:SetWidth(total)
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

  row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
  row.selectedTex:SetAllPoints()
  row.selectedTex:SetColorTexture(0.2, 0.6, 1, 0.25)
  row.selectedTex:Hide()

  row.cells = {}
  local x = 0
  for i, col in ipairs(COLUMNS) do
    local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", row, "LEFT", x + 4, 0)
    fs:SetWidth(col.width - 8)
    fs:SetJustifyH(col.justify)
    fs:SetWordWrap(false)
    row.cells[i] = fs
    x = x + col.width
  end

  row:SetScript("OnClick", function(self)
    selected = self.deal
    if ns.Buyer.deal and ns.Buyer.deal ~= selected and ns.Buyer.state == "ready" then
      ns.Buyer.state, ns.Buyer.deal, ns.Buyer.result = "idle", nil, nil
    end
    UI.Refresh()
  end)
  row:SetScript("OnDoubleClick", function(self)
    selected = self.deal
    ns.Buyer.Find(selected)
  end)
  row:SetScript("OnEnter", ShowRowTooltip)
  row:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return row
end

local function CreateButton(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function CreateMainFrame()
  local ah = AuctionHouseFrame
  frame = CreateFrame("Frame", "SuffixSniperFrame", ah)
  frame:SetPoint("TOPLEFT", ah, "TOPLEFT", 6, -26)
  frame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -6, 28)
  frame:SetFrameLevel(ah:GetFrameLevel() + 10)
  frame:EnableMouse(true)
  frame:Hide()
  ah.SuffixSniperFrame = frame

  local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
  bg:SetAllPoints()
  bg:SetColorTexture(0.04, 0.04, 0.05, 0.95)

  frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  frame.title:SetPoint("TOPLEFT", 12, -10)
  frame.title:SetText("Suffix Sniper")

  frame.sources = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.sources:SetPoint("LEFT", frame.title, "RIGHT", 16, 0)

  -- Column headers (click to sort)
  local x = 0
  for _, col in ipairs(COLUMNS) do
    local h = CreateFrame("Button", nil, frame)
    h:SetSize(col.width, 18)
    h:SetPoint("TOPLEFT", frame, "TOPLEFT", 10 + x, -36)
    local fs = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("LEFT", 4, 0)
    fs:SetPoint("RIGHT", -4, 0)
    fs:SetJustifyH(col.justify)
    fs:SetText(col.title)
    h:SetScript("OnClick", function()
      if sortKey == col.key then sortDesc = not sortDesc else sortKey, sortDesc = col.key, true end
      SortDeals()
      UI.Refresh()
    end)
    x = x + col.width
  end

  rows = {}
  for i = 1, NUM_ROWS do rows[i] = CreateRow(frame, i) end

  frame:EnableMouseWheel(true)
  frame:SetScript("OnMouseWheel", function(_, delta)
    local maxOffset = math.max(0, #ns.deals - NUM_ROWS)
    offset = math.min(maxOffset, math.max(0, offset - delta * 3))
    UI.Refresh()
  end)

  buttons = {}
  buttons.scan = CreateButton(frame, "Full Scan", 100, function() ns.Scanner.FullScan() end)
  buttons.scan:SetPoint("BOTTOMLEFT", 10, 8)
  buttons.analyze = CreateButton(frame, "Analyze", 90, function() ns.Scanner.Analyze(false) end)
  buttons.analyze:SetPoint("LEFT", buttons.scan, "RIGHT", 6, 0)
  buttons.buy = CreateButton(frame, "Buy", 160, function() ns.Buyer.Buy() end)
  buttons.buy:SetPoint("BOTTOMRIGHT", -10, 8)
  buttons.find = CreateButton(frame, "Find", 90, function() ns.Buyer.Find(selected) end)
  buttons.find:SetPoint("RIGHT", buttons.buy, "LEFT", -6, 0)

  frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.status:SetPoint("LEFT", buttons.analyze, "RIGHT", 10, 0)
  frame.status:SetPoint("RIGHT", buttons.find, "LEFT", -10, 0)
  frame.status:SetJustifyH("LEFT")
  frame.status:SetWordWrap(true)

  frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  frame.empty:SetPoint("CENTER")
  frame.empty:SetWidth(500)
  frame.empty:SetText("No deals yet.\nRun a full scan here or with Auctionator; results show up automatically.\nType /ssn help for settings.")

  frame:SetScript("OnShow", UI.Refresh)

  -- Hide our panel whenever Blizzard (or Auctionator) switches to another tab.
  hooksecurefunc(ah, "SetDisplayMode", function(_, mode)
    if mode ~= DISPLAY_MODE then frame:Hide() end
  end)
end

local function CreateTab()
  local ah = AuctionHouseFrame
  if tab or not ah or not ah.Tabs then return end
  local id = #ah.Tabs + 1
  for _, template in ipairs({ "AuctionHouseFrameTabTemplate", "PanelTabButtonTemplate" }) do
    local ok, t = pcall(CreateFrame, "Button", "SuffixSniperAHTab", ah, template)
    if ok and t then tab = t break end
  end
  if not tab then return end
  tab:SetID(id)
  tab:SetText("Suffix Sniper")
  tab:SetPoint("LEFT", ah.Tabs[#ah.Tabs], "RIGHT", 3, 0)
  pcall(PanelTemplates_TabResize, tab, 0)
  table.insert(ah.Tabs, tab)
  pcall(PanelTemplates_SetNumTabs, ah, #ah.Tabs)
  tab:SetScript("OnClick", function(self)
    PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
    pcall(ah.SetDisplayMode, ah, DISPLAY_MODE)
    pcall(PanelTemplates_SetTab, ah, self:GetID())
    frame:Show()
  end)
  tab:Show()
end

ns.On("AUCTION_HOUSE_SHOW", function()
  -- Wait a moment so Auctionator's own tabs exist first and ours goes after them.
  C_Timer.After(0.5, function()
    if not frame then CreateMainFrame() end
    CreateTab()
  end)
end)

function UI.Open()
  if tab and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
    tab:Click()
    return true
  end
  return false
end

function UI.Refresh()
  if not frame or not frame:IsShown() then return end
  local P = ns.Pricing
  frame.sources:SetText(("TSM: %s   Auctionator: %s   Price mode: %s   Min profit: %s   Min under: %d%%"):format(
    P.HasTSM() and "|cff40ff40on|r" or "|cffff4040off|r",
    P.HasAuctionator() and "|cff40ff40on|r" or "|cffff4040off|r",
    ns.settings.priceMode, ns.Money(ns.settings.minProfit), ns.settings.minDiscount * 100))

  local deals = ns.deals
  if selected then
    local still = false
    for _, d in ipairs(deals) do if d == selected then still = true break end end
    if not still then selected = nil end
  end
  offset = math.min(offset, math.max(0, #deals - NUM_ROWS))
  for i, row in ipairs(rows) do
    local d = deals[i + offset]
    row.deal = d
    if d then
      row.cells[1]:SetText(d.link)
      row.cells[2]:SetText(ns.Money(d.buyout))
      row.cells[3]:SetText(ns.Money(d.value))
      row.cells[4]:SetText(ns.Money(d.profit))
      row.cells[5]:SetText(("%d%%"):format(d.discount * 100))
      row.cells[6]:SetText(SOURCE_LABEL[d.source] or d.source or "")
      row.cells[7]:SetText(NoteFor(d))
      row.selectedTex:SetShown(d == selected)
      row:Show()
    else
      row:Hide()
    end
  end
  frame.empty:SetShown(#deals == 0)
  frame.status:SetText(ns.status or "")

  local B = ns.Buyer
  buttons.find:SetEnabled(selected ~= nil and B.state ~= "searching" and B.state ~= "buying")
  local ready = B.state == "ready" and B.result and B.deal == selected
  buttons.buy:SetEnabled(ready and true or false)
  buttons.buy:SetText(ready and ("Buy " .. ns.Money(B.result.buyoutAmount)) or "Buy")
  buttons.scan:SetEnabled(ns.Scanner.CanFullScan())
end
