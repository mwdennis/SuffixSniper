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
  bg:SetColorTexture(0.04, 0.04, 0.05, 1)

  -- The window title says "Suffix Sniper" while our tab is open; this line sits right
  -- of the character portrait, which overlaps the panel's top-left corner.
  frame.sources = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.sources:SetPoint("TOPLEFT", 64, -12)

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
    if mode ~= DISPLAY_MODE then UI.HidePanel() end
  end)

  -- Lay the tabs out the moment the window appears (reopening it, or switching back from
  -- TSM), instead of waiting for the once-a-second check.
  ah:HookScript("OnShow", function() if UI.OnAHShown then UI.OnAHShown() end end)
end

UI.debug = {}

--- Every tab hanging under the auction house window except ours, sorted left to right.
--- Other addons (Auctionator, TSM, Waylaid) add tabs that aren't in AuctionHouseFrame.Tabs,
--- so look at every button along the bottom edge rather than trusting that list.
-- Screen position in pixels, so frames with different parents/scales can be compared.
local function ScreenTop(f) local v = f:GetTop() return v and v * f:GetEffectiveScale() end
local function ScreenLeft(f) local v = f:GetLeft() return v and v * f:GetEffectiveScale() end

--- Every visible tab in the auction house's tab row except ours, sorted left to right.
--- Auctionator, Waylaid and TSM don't parent their tabs to AuctionHouseFrame, so instead of
--- looking at its children, find every button lined up with Blizzard's own Buy tab.
--- True only while Blizzard's auction house window is actually on screen. TSM hides it
--- (or moves it away) while its own auction UI is open; laying out tabs then would match
--- TSM's buttons instead of the real tab row.
local function AHOnScreen()
  local ah = AuctionHouseFrame
  local ref = ah and (ah.BuyTab or (ah.Tabs and ah.Tabs[1]))
  if not ref or not ah:IsVisible() or not ref:IsVisible() then return false end
  if ah:GetEffectiveAlpha() < 0.1 then return false end
  local left, right = ScreenLeft(ah), ah:GetRight() and ah:GetRight() * ah:GetEffectiveScale()
  local screenRight = UIParent:GetRight() * UIParent:GetEffectiveScale()
  return left ~= nil and right ~= nil and right > 0 and left < screenRight
end

local function BottomTabs(ah, includeSelf)
  if not AHOnScreen() then return {} end
  local ref = ah.BuyTab or (ah.Tabs and ah.Tabs[1])
  local refTop = ref and ScreenTop(ref)
  local ahLeft, ahRight = ScreenLeft(ah), ah:GetRight() and ah:GetRight() * ah:GetEffectiveScale()
  if not refTop or not ahLeft or not ahRight then return {} end
  local tolerance = 6 * ref:GetEffectiveScale()
  local refHeight = ref:GetHeight() * ref:GetEffectiveScale()
  local isSecret = issecretvalue or function() return false end

  -- Returns the frame's screen left edge if it sits in the tab row, else nil.
  -- Protected frames can hand back "secret" values that addons may not test, and
  -- forbidden frames can't be inspected at all; skip both. pcall catches anything else.
  local function RowLeft(f)
    if (f == tab and not includeSelf) or (f.IsForbidden and f:IsForbidden()) then return nil end
    if f:GetObjectType() ~= "Button" then return nil end
    local visible = f:IsVisible()
    if isSecret(visible) or not visible then return nil end
    local top, left = f:GetTop(), f:GetLeft()
    local scale = f:GetEffectiveScale()
    if isSecret(top) or isSecret(left) or isSecret(scale) or not top or not left then return nil end
    top, left = top * scale, left * scale
    -- A tab sits on the Buy tab's line, starts within (or just past) the window, is about
    -- as tall as the Buy tab, and has a text label. The label and height checks keep out
    -- icon buttons that happen to line up, such as Bagnon's bag slots.
    if math.abs(top - refTop) > tolerance or left < ahLeft - 20 or left > ahRight + 300 then return nil end
    local height = f:GetHeight()
    if isSecret(height) or not height or math.abs(height * scale - refHeight) > tolerance * 2 then return nil end
    local text = f.GetText and f:GetText()
    if isSecret(text) or type(text) ~= "string" or not text:match("%S") then return nil end
    return left
  end

  local tabs, lefts = {}, {}
  local f = EnumerateFrames()
  while f do
    local ok, left = pcall(RowLeft, f)
    if ok and left then
      tabs[#tabs + 1] = f
      lefts[f] = left
    end
    f = EnumerateFrames(f)
  end
  table.sort(tabs, function(a, b) return lefts[a] < lefts[b] end)
  return tabs
end

local function TabLabel(t)
  local text = t.GetText and t:GetText()
  if text and text ~= "" then return text end
  return t:GetName() or "unnamed button"
end

--- TradeSkillMaster's "TSM" tab, found by its label or frame name.
local function IsTSMTab(t)
  local text = t.GetText and t:GetText()
  local name = t:GetName()
  return (text and text:upper():match("^%s*TSM")) or (name and (name:match("TSM") or name:match("TradeSkillMaster")))
end

--- Our tab goes just left of TSM's tab (TSM's is shifted right to make room).
--- Without TSM it goes after the rightmost tab.
--- Move a frame to a single new anchor. If the game refuses (e.g. "Cannot anchor to a
--- region dependent on it"), put the frame's previous anchors back, so a refused move never
--- leaves a tab with no position (and therefore invisible, along with every tab anchored
--- to it). Returns true if the new anchor took.
local function SafeAnchor(f, point, rel, relPoint, x, y)
  local saved = {}
  for i = 1, f:GetNumPoints() do saved[i] = { f:GetPoint(i) } end
  local ok = pcall(function()
    f:ClearAllPoints()
    f:SetPoint(point, rel, relPoint, x, y)
  end)
  if not ok then
    f:ClearAllPoints()
    for _, p in ipairs(saved) do pcall(f.SetPoint, f, unpack(p)) end
  end
  return ok
end

local function AnchorTab()
  local ah = AuctionHouseFrame
  local tabs = BottomTabs(ah)
  local labels, tsmIndex = {}, nil
  for i, t in ipairs(tabs) do
    labels[i] = TabLabel(t)
    if not tsmIndex and IsTSMTab(t) then tsmIndex = i end
  end
  UI.debug.row = table.concat(labels, ", ")

  local function Fallback(reason)
    if #tabs > 0 and SafeAnchor(tab, "LEFT", tabs[#tabs], "RIGHT", 3, 0) then
      UI.debug.anchor = labels[#labels] .. " (" .. reason .. ")"
    else
      tab:ClearAllPoints()
      tab:SetPoint("TOPLEFT", ah, "BOTTOMLEFT", 20, 2)
      UI.debug.anchor = "placed at bottom-left (" .. reason .. ")"
    end
  end

  if tsmIndex and tsmIndex > 1 then
    local tsm, before = tabs[tsmIndex], tabs[tsmIndex - 1]
    -- Ours after the tab left of TSM, then TSM after ours. Either move can be refused if
    -- other code anchored these tabs in a way that would make a loop; then ours goes at
    -- the end of the row and TSM keeps its own position.
    if SafeAnchor(tab, "LEFT", before, "RIGHT", 3, 0) and SafeAnchor(tsm, "LEFT", tab, "RIGHT", 3, 0) then
      UI.debug.anchor = labels[tsmIndex - 1] .. " (left of TSM)"
      return
    end
    Fallback("could not move the TSM tab")
  elseif #tabs > 0 then
    Fallback("TSM tab not found")
  else
    Fallback("no other tabs found")
  end
end

local function ScreenRight(f) local v = f:GetRight() return v and v * f:GetEffectiveScale() end

local function TextWidth(t)
  local fs = t.Text or (t.GetFontString and t:GetFontString())
  if not fs then return 0 end
  local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
  return (w or 0) * fs:GetEffectiveScale()
end

local function SetTabWidth(t, width)
  if not pcall(PanelTemplates_TabResize, t, 0, width) then t:SetWidth(width) end
  if t:GetWidth() ~= width then t:SetWidth(width) end
end

--- If the tab row runs past the auction house window's right edge, narrow every tab to
--- its label plus an even share of padding (so mostly-empty tabs like Buy and Sell give up
--- the most room) and chain them left to right with Blizzard's own gap.
local MIN_PADDING = 16 -- screen pixels around each label, in total
local function FitRow()
  local ah = AuctionHouseFrame
  local tabs = BottomTabs(ah, true)
  local n = #tabs
  if n < 2 then return end
  -- Only touch a row that starts with Blizzard's Buy tab and includes ours.
  local hasOurs = false
  for _, t in ipairs(tabs) do if t == tab then hasOurs = true end end
  if tabs[1] ~= (ah.BuyTab or ah.Tabs[1]) or not hasOurs then
    UI.debug.fit = "skipped: tab row not recognised"
    return
  end
  local ahRight = ScreenRight(ah)
  local rowLeft = ScreenLeft(tabs[1])
  local gap = ScreenLeft(tabs[2]) - ScreenRight(tabs[1])
  gap = math.max(-20, math.min(10, gap))
  local available = ahRight - rowLeft - 6
  local rowWidth = ScreenRight(tabs[n]) - rowLeft
  if rowWidth <= available then
    UI.debug.fit = ("row fits (%d of %d px)"):format(rowWidth, available)
    return
  end
  local textTotal = 0
  local text = {}
  for i, t in ipairs(tabs) do
    text[i] = TextWidth(t)
    textTotal = textTotal + text[i]
  end
  local padding = (available - textTotal - gap * (n - 1)) / n
  padding = math.max(MIN_PADDING, padding)
  for i = 1, n do
    if text[i] + padding > 300 * tabs[i]:GetEffectiveScale() then
      UI.debug.fit = "skipped: computed tab width looked wrong"
      return
    end
  end
  for i, t in ipairs(tabs) do
    local scale = t:GetEffectiveScale()
    SetTabWidth(t, math.floor((text[i] + padding) / scale + 0.5))
    if i > 1 then
      SafeAnchor(t, "LEFT", tabs[i - 1], "RIGHT", gap / scale, 0)
    end
  end
  UI.debug.fit = ("narrowed %d tabs to fit %d px (padding %d px each)"):format(n, available, padding)
end

-- Tab highlighting. Blizzard only updates the tabs in AuctionHouseFrame.Tabs, and other
-- addons (Waylaid) keep their own highlight, so we set every tab's look ourselves.
local function SetTabSelected(t, isSelected)
  pcall(isSelected and PanelTemplates_SelectTab or PanelTemplates_DeselectTab, t)
end

function UI.ShowPanel()
  local ah = AuctionHouseFrame
  pcall(ah.SetDisplayMode, ah, DISPLAY_MODE)
  for _, t in ipairs(BottomTabs(ah)) do SetTabSelected(t, false) end
  SetTabSelected(tab, true)
  pcall(ah.SetTitle, ah, "Suffix Sniper")
  frame:Show()
end

function UI.HidePanel()
  if frame then frame:Hide() end
  if tab then SetTabSelected(tab, false) end
end

-- Clicking any other tab in the row (including other addons' tabs, which don't go through
-- SetDisplayMode) closes our panel and un-highlights our tab.
local hookedTabs = {}
local function HookRowTabs()
  for _, t in ipairs(BottomTabs(AuctionHouseFrame)) do
    if not hookedTabs[t] then
      hookedTabs[t] = true
      t:HookScript("OnClick", function() UI.HidePanel() end)
    end
  end
end

-- The last good layout (tab frames in order, widths, gaps), measured once the window had
-- settled. Reapplied the instant the window opens: right then, positions read from the
-- game are stale, so working the layout out from them put tabs in the wrong places.
local cachedLayout

local function RecordLayout()
  local ah = AuctionHouseFrame
  local tabs = BottomTabs(ah, true)
  local hasOurs = false
  for _, t in ipairs(tabs) do if t == tab then hasOurs = true end end
  if #tabs < 2 or not hasOurs or tabs[1] ~= (ah.BuyTab or ah.Tabs[1]) then return end
  local layout = {}
  for i, t in ipairs(tabs) do
    local scale = t:GetEffectiveScale()
    local gap = 0
    if i > 1 then
      gap = (ScreenLeft(t) - ScreenRight(tabs[i - 1])) / scale
      if gap < -20 or gap > 20 then return end -- overlapping or spread out: not a good layout
    end
    layout[i] = { frame = t, width = t:GetWidth(), gap = gap }
  end
  cachedLayout = layout
end

local placing = false

local function ApplyCachedLayout()
  if not cachedLayout or not tab then return end
  placing = true
  local prev
  for _, entry in ipairs(cachedLayout) do
    local t = entry.frame
    if t:IsShown() then
      if prev then
        SetTabWidth(t, entry.width)
        SafeAnchor(t, "LEFT", prev, "RIGHT", entry.gap, 0)
      end
      prev = t
    end
  end
  placing = false
end

local function PlaceTab()
  if not AHOnScreen() then return false end
  placing = true
  AnchorTab()
  pcall(HookRowTabs)
  local ok, err = pcall(FitRow)
  if ok then pcall(RecordLayout) end
  placing = false
  if not ok then UI.debug.fit = "error: " .. tostring(err) end
  return true
end

--- Our tab should have exactly one anchor and a tab-sized width. Anything else means some
--- other code moved or stretched it.
local function TabLooksWrong()
  return tab:GetNumPoints() ~= 1 or (tab:GetWidth() or 0) > 300
end

-- If anything other than PlaceTab moves or resizes our tab, put it back on the next frame.
local repairQueued = false
local function QueueRepair()
  if placing or repairQueued then return end
  repairQueued = true
  C_Timer.After(0, function()
    repairQueued = false
    if tab and TabLooksWrong() then
      UI.debug.repairs = (UI.debug.repairs or 0) + 1
      PlaceTab()
    end
  end)
end

local function CreateTab()
  local ah = AuctionHouseFrame
  if tab then return PlaceTab() end
  local id = (ah.Tabs and #ah.Tabs or 0) + 1
  for _, template in ipairs({ "AuctionHouseFrameTabTemplate", "PanelTabButtonTemplate", "UIPanelButtonTemplate" }) do
    local ok, t = pcall(CreateFrame, "Button", "SuffixSniperAHTab", ah, template)
    if ok and t then
      tab = t
      UI.debug.template = template
      break
    end
  end
  if not tab then error("could not create the tab button") end
  tab:SetID(id)
  tab:SetText("Sniper")
  tab:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Suffix Sniper")
    GameTooltip:Show()
  end)
  tab:HookScript("OnLeave", function() GameTooltip:Hide() end)
  if UI.debug.template == "UIPanelButtonTemplate" then tab:SetSize(110, 24) end
  pcall(PanelTemplates_TabResize, tab, 0)
  -- Deliberately NOT added to AuctionHouseFrame.Tabs: Blizzard (and addons such as TSM)
  -- re-lay out every tab in that list, which added a second anchor to ours and stretched it
  -- across the screen. We position and highlight our tab ourselves.
  for _, method in ipairs({ "SetPoint", "SetAllPoints", "SetWidth", "SetSize" }) do
    hooksecurefunc(tab, method, QueueRepair)
  end
  tab:SetScript("OnClick", function()
    PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
    UI.ShowPanel()
  end)
  tab:Show()
  -- The tab template starts out drawn as selected; show it as a normal tab until clicked.
  SetTabSelected(tab, false)
  -- Not placed yet: right after the window opens positions are stale. Check() places it.
end

local function Setup()
  if not AuctionHouseFrame then
    UI.debug.error = "AuctionHouseFrame does not exist"
    return
  end
  local ok, err = pcall(function()
    if not frame then CreateMainFrame() end
    CreateTab()
  end)
  UI.debug.error = (not ok) and tostring(err) or nil
  if not ok then ns.Print("|cffff4040Could not add the tab:|r", err, "- type /ssn debug and send this to the developer") end
end

-- While the auction house is open, check once a second whether Blizzard's window has
-- (re)appeared on screen - first open, or switching back from TSM's UI - and lay the tabs
-- out then, twice (other addons may still be adding or moving their own tabs).
local watcher, wasOnScreen

local function Check()
  local onScreen = AHOnScreen()
  if onScreen and tab and wasOnScreen and not placing and TabLooksWrong() then
    UI.debug.repairs = (UI.debug.repairs or 0) + 1
    PlaceTab()
  end
  if onScreen and not wasOnScreen then
    if not tab then Setup() end
    -- Instantly: reapply the last good layout (no position reading needed), now and on
    -- the next frame in case Blizzard or another addon resets the tabs right after us.
    ApplyCachedLayout()
    C_Timer.After(0, ApplyCachedLayout)
    -- Once the window has settled: work the layout out from real positions (this also
    -- refreshes the saved layout), and again later for addons that add tabs slowly.
    C_Timer.After(0.3, function() if tab then PlaceTab() end end)
    C_Timer.After(1.5, function() if tab then PlaceTab() end end)
  end
  wasOnScreen = onScreen
end

function UI.OnAHShown()
  wasOnScreen = false
  Check()
end

ns.On("AUCTION_HOUSE_SHOW", function()
  wasOnScreen = false
  if not frame and AuctionHouseFrame then pcall(CreateMainFrame) end
  if watcher then watcher:Cancel() end
  Check()
  watcher = C_Timer.NewTicker(1, Check)
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  if watcher then watcher:Cancel() watcher = nil end
  wasOnScreen = false
end)

function UI.Debug()
  local ah = AuctionHouseFrame
  ns.Print("AuctionHouseFrame:", ah and (ah:IsShown() and "open" or "closed") or "missing")
  ns.Print("Blizzard tab list size:", ah and ah.Tabs and #ah.Tabs or "none")
  ns.Print("Tab:", tab and ((tab:IsShown() and "shown" or "hidden") .. ", template " .. tostring(UI.debug.template)) or "not created")
  if tab then
    local l, b, w, h = tab:GetRect()
    ns.Print(("Tab position: x=%s y=%s w=%s h=%s, anchored to %s"):format(
      tostring(l and math.floor(l)), tostring(b and math.floor(b)), tostring(w and math.floor(w)),
      tostring(h and math.floor(h)), tostring(UI.debug.anchor)))
    ns.Print("Tabs found in the row:", UI.debug.row or "?")
    ns.Print("Row fit:", UI.debug.fit or "not checked")
    ns.Print(("Tab anchors: %d, repairs this session: %d"):format(tab:GetNumPoints(), UI.debug.repairs or 0))
  end
  ns.Print("Panel:", frame and "created" or "not created")
  ns.Print("Last error:", UI.debug.error or "none")
  ns.Print("TSM:", ns.Pricing.HasTSM() and "found" or "not found", " Auctionator:", ns.Pricing.HasAuctionator() and "found" or "not found")
  ns.Print("Game interface version:", select(4, GetBuildInfo()))
end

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
