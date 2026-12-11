-- The "Suffix Sniper" tab at the bottom of the auction house window.
local _, ns = ...

local UI = {}
ns.UI = UI

local MAX_ROWS = 40        -- rows created; as many as fit are shown
local ROW_HEIGHT = 20
local BOX_HEIGHT = 21
local BOX_TOP = -4         -- top of the two rows of setting boxes
local HEADER_TOP = BOX_TOP - 2 * BOX_HEIGHT - 2 - 6
local LIST_TOP = HEADER_TOP - 22  -- first row's top, below the column headers
local LIST_BOTTOM = 40     -- space kept for the buttons under the list
local SCROLLBAR_SPACE = 22
local visibleRows = 16

-- Blizzard's auction house atlases (what the native lists and Auctionator use), with a
-- plain fallback if an atlas doesn't exist on this client.
local function SetAtlasOr(texture, atlas, r, g, b, a)
  if not pcall(texture.SetAtlas, texture, atlas) then texture:SetColorTexture(r, g, b, a) end
end
local DISPLAY_MODE = { "SuffixSniperFrame" }

local COLUMNS = {
  { key = "name",     title = "Item",   width = 235, justify = "LEFT" },
  { key = "buyout",   title = "Buyout", width = 95,  justify = "RIGHT" },
  { key = "resale",   title = "Resell at", width = 95, justify = "RIGHT" },
  { key = "profit",   title = "Profit", width = 95,  justify = "RIGHT" },
  { key = "discount", title = "Under",  width = 55,  justify = "RIGHT" },
  { key = "source",   title = "Price",  width = 75,  justify = "LEFT" },
  { key = "note",     title = "Note",   fill = true, justify = "LEFT" }, -- stretches to the panel's edge
}

local SOURCE_LABEL = { history = "own scans", auctionator = "Auctionator", model = "TSM model", blend = "blend",
  sales = "your sales", uncertain = "uncertain" }

-- Summary-mode results have no item link; show the item from its item key instead.
local function SetDealTooltip(d)
  if d.link then return GameTooltip:SetHyperlink(d.link) end
  -- Summary-scan deals before Find: a link built from the suffix shows its stats.
  if d.previewLink and pcall(GameTooltip.SetHyperlink, GameTooltip, d.previewLink) then
    GameTooltip:AddLine("Stats for this suffix; after Find, the exact auction's.", 0.6, 0.6, 0.6, true)
    return
  end
  local k = d.itemKey
  if k and GameTooltip.SetItemKey and pcall(GameTooltip.SetItemKey, GameTooltip, k.itemID, k.itemLevel, k.itemSuffix) then return end
  GameTooltip:SetItemByID(d.itemID)
  GameTooltip:AddLine(d.name, 1, 1, 1)
end

local frame, tab, rows, buttons
local offset, selected = 0, nil
-- Default sort: Under % (discount), highest first. Suffixes you've sold before always
-- come first; within each group, the chosen column decides.
local sortKey, sortDesc = "discount", true

local function SortDeals()
  local key = sortKey
  if key == "name" or key == "source" or key == "note" then key = "discount" end
  table.sort(ns.deals, function(a, b)
    local soldA, soldB = (a.soldCount or 0) > 0, (b.soldCount or 0) > 0
    if soldA ~= soldB then return soldA end
    if sortDesc then return (a[key] or 0) > (b[key] or 0) end
    return (a[key] or 0) < (b[key] or 0)
  end)
end
UI.SortDeals = SortDeals

-- Short notes for the list; long = true for the row tooltip's full version.
local function NoteFor(d, long)
  local parts = {}
  if (d.held or 0) > 0 then
    local room = (ns.settings.maxHeld or 0) > 0 and (ns.settings.maxHeld - d.held) or nil
    parts[#parts + 1] = long
      and ("|cff40c0ffyou already hold %d%s|r"):format(d.held, room and (" (room for %d more under your limit of %d)"):format(room, ns.settings.maxHeld) or "")
      or ("|cff40c0ffhave %d|r"):format(d.held)
  end
  if (d.soldCount or 0) > 0 then
    local sale = d.lastSale
    parts[#parts + 1] = long and sale
      and ("|cffffd100you've sold this suffix %d time%s, last on %s for %s|r"):format(
        d.soldCount, d.soldCount == 1 and "" or "s", date("%b %d", sale.time), ns.Money(sale.price))
      or ("|cffffd100sold %dx|r"):format(d.soldCount)
  end
  if d.pricedAsBase then
    parts[#parts + 1] = long and "|cff40ff40priced like an ordinary suffix|r" or "|cff40ff40base|r"
  end
  if d.source == "uncertain" then
    parts[#parts + 1] = long and "|cffff8040price history looks unreliable (far above the TSM model), using the model|r"
      or "|cffff8040uncertain|r"
  end
  if (d.count or 1) > 1 then parts[#parts + 1] = "x" .. d.count end
  if (d.setCount or 1) > 1 then
    parts[#parts + 1] = (long and "|cff40c0ffbuy the %d cheapest for %s, then list all at %s (profit is for all %d)|r"
      or "|cff40c0ffbuy %d for %s|r"):format(d.setCount, ns.Money(d.setCost), ns.Money(d.resale), d.setCount)
  end
  if (d.others or 0) > 0 then
    if d.competitorPrice then
      parts[#parts + 1] = (long and "%d other%s listed from %s" or "%d%s from %s"):format(
        d.others, long and (d.others == 1 and "" or "s") or "", ns.Money(d.competitorPrice))
    else
      parts[#parts + 1] = long and (d.others .. " others listed (prices known after Find)") or (d.others .. " listed")
    end
  end
  if long and d.premiumWhy == "auto" then parts[#parts + 1] = "premium suffix by price (not on your list)" end
  if long and d.premiumWhy == "learned" then parts[#parts + 1] = "premium suffix by learned premium (not on your list)" end
  return table.concat(parts, long and "; " or ", ")
end

local function ShowRowTooltip(row)
  local d = row.deal
  if not d then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  SetDealTooltip(d)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Suffix Sniper", 0.2, 1, 0.6)
  local s = d.sources or {}
  local function Line(left, right) GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1) end
  local notes = NoteFor(d, true)
  if notes ~= "" then GameTooltip:AddLine("Notes: " .. notes, 1, 0.82, 0, true) end
  Line("Value used (" .. (SOURCE_LABEL[d.source] or d.source or "?") .. ")", ns.Money(d.value))
  Line("Cheapest other listing", d.competitorPrice and ns.Money(d.competitorPrice)
    or ((d.others or 0) > 0 and (d.others .. " others, prices known after Find") or "none"))
  Line("Resell at (just under the cheapest other)", ns.Money(d.resale or d.value))
  Line("Your sales of this suffix", s.sales and (ns.Money(s.sales) .. " (" .. s.salesCount .. " sales)")
    or ((s.salesCount or 0) > 0 and (s.salesCount .. " sale(s), not enough yet") or "-"))
  Line("Own scans (this suffix)", s.history and (ns.Money(s.history) .. " (" .. s.historyDays .. " days)") or "-")
  Line("Auctionator history (this suffix)", s.auctionator and (ns.Money(s.auctionator) .. " (" .. s.auctionatorDays .. " days)") or "-")
  Line("TSM " .. ns.settings.tsmBaseSource .. " (plain item)", ns.Money(s.tsmBase))
  Line("Suffix premium (" .. (s.premiumKind or "learned") .. ")", s.premium and ("x" .. ("%.2f"):format(s.premium)) or "-")
  Line("TSM model (plain item x premium)", ns.Money(s.model))
  Line("Other suffixes of this item", ns.Money(d.base))
  Line("Sale rate / sold per day (region)", (d.saleRate and ("%d%%"):format(d.saleRate * 100 + 0.5) or "?")
    .. " / " .. (d.soldPerDay and ("%.1f"):format(d.soldPerDay) or "?"))
  if (d.relistCost or 0) > 0 then Line("Expected relisting deposits", "-" .. ns.Money(d.relistCost)) end
  GameTooltip:AddDoubleLine("Seller", d.owner or "?", 1, 1, 1, 1, 1, 1)
  GameTooltip:Show()
end

local function CreateRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, LIST_TOP - (index - 1) * ROW_HEIGHT)
  row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -10 - SCROLLBAR_SPACE, LIST_TOP - (index - 1) * ROW_HEIGHT)

  -- Native auction house row look: alternating stripes, hover glow, selected glow.
  local stripe = row:CreateTexture(nil, "BACKGROUND")
  stripe:SetAllPoints()
  SetAtlasOr(stripe, "auctionhouse-rowstripe-" .. (index % 2 == 1 and 1 or 2), 1, 1, 1, index % 2 == 0 and 0.03 or 0)

  local highlight = row:CreateTexture(nil, "HIGHLIGHT")
  highlight:SetAllPoints()
  SetAtlasOr(highlight, "auctionhouse-ui-row-highlight", 1, 1, 1, 0.08)
  highlight:SetBlendMode("ADD")

  -- Gold tint for suffixes you've sold before.
  row.soldTex = row:CreateTexture(nil, "BORDER")
  row.soldTex:SetAllPoints()
  row.soldTex:SetColorTexture(1, 0.82, 0, 0.12)
  row.soldTex:Hide()

  row.selectedTex = row:CreateTexture(nil, "ARTWORK")
  row.selectedTex:SetAllPoints()
  SetAtlasOr(row.selectedTex, "auctionhouse-ui-row-select", 0.2, 0.6, 1, 0.25)
  row.selectedTex:SetBlendMode("ADD")
  row.selectedTex:Hide()

  -- Item icon before the name, like the native list.
  row.icon = row:CreateTexture(nil, "OVERLAY")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)

  row.cells = {}
  local x = 0
  for i, col in ipairs(COLUMNS) do
    local fs = row:CreateFontString(nil, "OVERLAY", i == 1 and "GameFontHighlight" or "GameFontHighlightSmall")
    fs:SetPoint("LEFT", row, "LEFT", x + 4 + (i == 1 and 20 or 0), 0)
    if col.fill then
      fs:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    else
      fs:SetWidth(col.width - 8 - (i == 1 and 20 or 0))
    end
    fs:SetJustifyH(col.justify)
    fs:SetWordWrap(false)
    row.cells[i] = fs
    x = x + (col.width or 0)
  end

  row:SetScript("OnClick", function(self)
    selected = self.deal
    if ns.Buyer.deal and ns.Buyer.deal ~= selected and ns.Buyer.state == "ready" then
      ns.Buyer.CancelReady()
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

-- Raised tab like the auction house's (and Auctionator's) column headers: the WhoFrame
-- column-tab texture in three slices, so it stretches to any width.
local TAB_TEXTURE = "Interface\\FriendsFrame\\WhoFrame-ColumnTabs"
-- A setting box drawn from the column-header art as a 3x3 grid: the header's top edge
-- (bevel included) is mirrored for the bottom edge, and the middle stretches, so the
-- box looks right at any height.
local BOX_U = { { 0, 0.078125, 5 }, { 0.078125, 0.90625 }, { 0.90625, 0.96875, 4 } }
local EDGE = 8 / 32
local BOX_V = { { 0, EDGE, 8 }, { EDGE, EDGE + 1 / 32 }, { EDGE, 0, 8 } }
local function MakeBox(parent, height)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(height)
  local grid = {}
  for r, v in ipairs(BOX_V) do
    grid[r] = {}
    for c, u in ipairs(BOX_U) do
      local t = b:CreateTexture(nil, "BACKGROUND")
      t:SetTexture(TAB_TEXTURE)
      t:SetTexCoord(u[1], u[2], v[1], v[2])
      if u[3] then t:SetWidth(u[3]) end
      if v[3] then t:SetHeight(v[3]) end
      grid[r][c] = t
    end
  end
  for r = 1, 3 do
    local L, M, R = grid[r][1], grid[r][2], grid[r][3]
    local vert = r == 1 and "TOP" or r == 3 and "BOTTOM" or nil
    if vert then
      L:SetPoint(vert .. "LEFT")
      R:SetPoint(vert .. "RIGHT")
    else
      L:SetPoint("TOPLEFT", grid[1][1], "BOTTOMLEFT")
      L:SetPoint("BOTTOMLEFT", grid[3][1], "TOPLEFT")
      R:SetPoint("TOPRIGHT", grid[1][3], "BOTTOMRIGHT")
      R:SetPoint("BOTTOMRIGHT", grid[3][3], "TOPRIGHT")
    end
    M:SetPoint("TOPLEFT", L, "TOPRIGHT")
    M:SetPoint("BOTTOMRIGHT", R, "BOTTOMLEFT")
  end
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("CENTER")
  return b
end

-- The auction house's gold display (its thin gold edge and dark fill), copied texture by
-- texture so the boxes look the same on whatever this client draws. Falls back to MakeBox.
local function MoneyBorder()
  local ah = AuctionHouseFrame
  return ah and (ah.MoneyFrameBorder or ah.MoneyFrameInset)
end
local function MakeGoldBox(parent, height, noFill)
  local src = MoneyBorder()
  local regions = src and { src:GetRegions() } or {}
  -- Only the border itself: the gold display also has a decorative bracket that sticks out
  -- past its edge, which repeated on every box looks like clutter.
  local textures = {}
  local sl, sr, st, sb = src:GetLeft(), src:GetRight(), src:GetTop(), src:GetBottom()
  UI.debug.goldPieces = {}
  for _, r in ipairs(regions) do
    if r.IsObjectType and r:IsObjectType("Texture") then
      local ok, l, rr, t, b = pcall(function() return r:GetLeft(), r:GetRight(), r:GetTop(), r:GetBottom() end)
      local outside = ok and l and sl and (l < sl - 2 or rr > sr + 2 or t > st + 2 or b < sb - 2)
      local atlas = r.GetAtlas and r:GetAtlas()
      table.insert(UI.debug.goldPieces, ("%s %dx%d%s"):format(atlas or tostring(r:GetTexture() or "?"),
        r:GetWidth() + 0.5, r:GetHeight() + 0.5, outside and " (left out)" or ""))
      if not outside then textures[#textures + 1] = r end
    end
  end
  if #textures == 0 then return MakeBox(parent, height) end
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(height)
  local fill = b:CreateTexture(nil, "BACKGROUND", nil, -8)
  fill:SetPoint("TOPLEFT", 2, -2)
  fill:SetPoint("BOTTOMRIGHT", -2, 2)
  fill:SetColorTexture(0, 0, 0, 0.55)
  if noFill then fill:Hide() end
  local copies = {}
  for _, r in ipairs(textures) do
    local layer, sub = r:GetDrawLayer()
    local t = b:CreateTexture(nil, layer, nil, sub)
    copies[r] = t
  end
  for r, t in pairs(copies) do
    local ok = pcall(function()
      local atlas = r:GetAtlas()
      if atlas then
        t:SetAtlas(atlas, false)
      else
        t:SetTexture(r:GetTexture())
        t:SetTexCoord(r:GetTexCoord())
      end
      t:SetVertexColor(r:GetVertexColor())
      t:SetBlendMode(r:GetBlendMode())
      t:SetSize(r:GetSize())
      for i = 1, r:GetNumPoints() do
        local point, rel, relPoint, x, y = r:GetPoint(i)
        if rel == src or rel == nil then
          t:SetPoint(point, b, relPoint, x, y)
        elseif copies[rel] then
          t:SetPoint(point, copies[rel], relPoint, x, y)
        end
      end
    end)
    if not ok then t:Hide() end
  end
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("CENTER")
  return b
end

local function MakeTab(parent, height)
  -- Blizzard's own auction house column header (the one Auctionator uses too).
  local ok, native = pcall(CreateFrame, "Button", nil, parent, "ColumnDisplayButtonShortTemplate")
  if ok and native then
    native:SetHeight(height)
    native:SetText(" ")
    native.text = native:GetFontString()
    native.text:ClearAllPoints()
    return native
  end
  -- Fallback: the WhoFrame column tab, drawn by hand.
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(height)
  local left = b:CreateTexture(nil, "BACKGROUND")
  left:SetTexture(TAB_TEXTURE)
  left:SetTexCoord(0, 0.078125, 0, 0.59375)
  left:SetSize(5, height)
  left:SetPoint("TOPLEFT")
  local right = b:CreateTexture(nil, "BACKGROUND")
  right:SetTexture(TAB_TEXTURE)
  right:SetTexCoord(0.90625, 0.96875, 0, 0.59375)
  right:SetSize(4, height)
  right:SetPoint("TOPRIGHT")
  local middle = b:CreateTexture(nil, "BACKGROUND")
  middle:SetTexture(TAB_TEXTURE)
  middle:SetTexCoord(0.078125, 0.90625, 0, 0.59375)
  middle:SetPoint("TOPLEFT", left, "TOPRIGHT")
  middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
  b:SetHighlightTexture("Interface\\PaperDollInfoFrame\\UI-Character-Tab-Highlight", "ADD")
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  return b
end

-- Small arrow on the sorted column: down = highest first, up = lowest first.
local function MakeSortArrow(header)
  local arrow = header:CreateTexture(nil, "OVERLAY")
  if not pcall(arrow.SetAtlas, arrow, "auctionhouse-ui-sortarrow", true) then
    arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    arrow:SetSize(9, 8)
  end
  arrow:Hide()
  return arrow
end

-- The settings shown in boxes along the top, and the command that changes each.
-- Boxes along the bottom, beside your gold: what's happened to Suffix Sniper buys.
local function Signed(amount)
  return amount < 0 and ("|cffff4040-" .. ns.Money(-amount) .. "|r") or ("|cff40ff40" .. ns.Money(amount) .. "|r")
end
local function ManyChars(items)
  local first
  for _, a in ipairs(items) do
    if first and a.char ~= first then return true end
    first = first or a.char
  end
  return false
end
local function OwnedLines(tt, title, owned, empty)
  tt:SetText(title, 1, 1, 1)
  local many = ManyChars(owned.items)
  if (owned.extra or 0) > 0 then
    tt:AddLine(("%d more with the same name%s not counted: you don't hold that many unsold Suffix Sniper buys of them."):format(
      owned.extra, owned.extra == 1 and " is" or " are"), 1, 0.5, 0.25, true)
  end
  if owned.count == 0 then return tt:AddLine(empty, 0.7, 0.7, 0.7, true) end
  for i, a in ipairs(owned.items) do
    if i > 15 then
      tt:AddLine(("... and %d more"):format(owned.count - 15), 0.7, 0.7, 0.7)
      break
    end
    local label = a.link or a.name
    if many then label = label .. " |cff999999" .. ns.CharLabel(a.char) .. "|r" end
    tt:AddDoubleLine(label, ns.Money(a.amount), 1, 1, 1, 1, 1, 1)
  end
end
-- When each of your characters last looked at its auctions.
local function AsOfLines(tt, times)
  local chars = {}
  for char in pairs(times or {}) do chars[#chars + 1] = char end
  table.sort(chars)
  if #chars == 0 then
    return tt:AddLine("Updates when the AH opens and after you post.", 0.7, 0.7, 0.7, true)
  end
  if #chars == 1 then
    return tt:AddLine(("As of %s; refreshed when the AH opens and after you post."):format(date("%H:%M", times[chars[1]])),
      0.7, 0.7, 0.7, true)
  end
  tt:AddLine("Each character as of its last visit to the AH:", 0.7, 0.7, 0.7, true)
  for _, char in ipairs(chars) do
    tt:AddDoubleLine("  " .. ns.CharLabel(char), date("%b %d %H:%M", times[char]), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
  end
end
-- A line chart in the Profit tooltip, like TSM's ledger graph: profit per day for the
-- last 30 days (or since you started), gold scale on the left with grid lines, dates along
-- the bottom.
local graph
local AXIS_W, PLOT_W, PLOT_H, DATE_H = 40, 270, 90, 14
local function Graph()
  if graph then return graph end
  graph = CreateFrame("Frame", nil, GameTooltip)
  graph:SetSize(AXIS_W + PLOT_W, PLOT_H + DATE_H + 4)
  graph.bg = graph:CreateTexture(nil, "BACKGROUND")
  graph.bg:SetColorTexture(0.03, 0.05, 0.05, 0.9)
  graph.bg:SetPoint("TOPLEFT", graph, "TOPLEFT", AXIS_W, 0)
  graph.bg:SetSize(PLOT_W, PLOT_H)
  graph.grid, graph.yLabels, graph.xLabels, graph.segments = {}, {}, {}, {}
  for i = 1, 5 do
    graph.grid[i] = graph:CreateTexture(nil, "BORDER")
    graph.grid[i]:SetColorTexture(1, 1, 1, 0.12)
    graph.grid[i]:SetHeight(1)
    graph.yLabels[i] = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    graph.yLabels[i]:SetJustifyH("RIGHT")
  end
  for i = 1, 6 do graph.xLabels[i] = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") end
  local function HideGraph() graph:Hide() end
  GameTooltip:HookScript("OnHide", HideGraph)
  GameTooltip:HookScript("OnTooltipCleared", HideGraph)
  return graph
end

-- A round step for the gold scale (1, 2 or 5 times a power of ten, in gold).
local function NiceStep(range)
  local raw = range / 4
  local p = 10 ^ math.floor(math.log10(math.max(raw, 1)))
  for _, m in ipairs({ 1, 2, 5, 10 }) do
    if raw <= m * p then return m * p end
  end
  return 10 * p
end

local function AddGraph(tt, daily)
  if not daily or #daily < 2 then return end
  local g = Graph()
  local first = tt:NumLines() + 1
  for _ = 1, 9 do tt:AddLine(" ") end
  tt:SetMinimumWidth(AXIS_W + PLOT_W + 16)
  local anchor = _G[tt:GetName() .. "TextLeft" .. first]
  if not anchor then return end
  g:ClearAllPoints()
  g:SetPoint("TOPLEFT", anchor, "TOPLEFT", -4, -10) -- a gap below the line above

  -- Drawn once the tooltip has its final width, to fill it (UI.FinishGraph).
  g.pending = daily
  g:Hide()
end

local function DrawGraph(g, daily, plotW)
  -- Scale, in gold, from the lowest to the highest day (0 always shown).
  local high, low = 0, 0
  for _, d in ipairs(daily) do
    high, low = math.max(high, d.profit / 10000), math.min(low, d.profit / 10000)
  end
  local step = NiceStep(math.max(high - low, 1))
  local top = math.ceil(high / step) * step
  local bottom = math.floor(low / step) * step
  if top == bottom then top = bottom + step end
  local function Y(gold) return PLOT_H * (gold - bottom) / (top - bottom) end

  -- Grid lines with gold labels.
  local n = 0
  for v = bottom, top + step / 2, step do
    n = n + 1
    if n > #g.grid then break end
    local y = Y(v)
    g.grid[n]:ClearAllPoints()
    g.grid[n]:SetPoint("BOTTOMLEFT", g, "TOPLEFT", AXIS_W, -PLOT_H + y)
    g.grid[n]:SetWidth(plotW)
    g.grid[n]:Show()
    g.yLabels[n]:ClearAllPoints()
    g.yLabels[n]:SetPoint("RIGHT", g, "TOPLEFT", AXIS_W - 4, -PLOT_H + y)
    g.yLabels[n]:SetText(("%d|cffffd100g|r"):format(v))
    g.yLabels[n]:Show()
  end
  for i = n + 1, #g.grid do g.grid[i]:Hide() g.yLabels[i]:Hide() end

  -- The line: one segment per pair of days.
  local function Point(k)
    return AXIS_W + plotW * (k - 1) / (#daily - 1), -PLOT_H + Y(daily[k].profit / 10000)
  end
  for k = 1, #daily - 1 do
    local seg = g.segments[k]
    if not seg then
      seg = g:CreateLine(nil, "ARTWORK")
      seg:SetThickness(2)
      seg:SetColorTexture(0.15, 0.85, 0.45, 1)
      g.segments[k] = seg
    end
    local x1, y1 = Point(k)
    local x2, y2 = Point(k + 1)
    seg:SetStartPoint("TOPLEFT", g, x1, y1)
    seg:SetEndPoint("TOPLEFT", g, x2, y2)
    seg:Show()
  end
  for k = #daily, #g.segments do g.segments[k]:Hide() end

  -- Dates along the bottom, ending on today: as many as fit (about one per 70px).
  local fit = math.max(2, math.floor(plotW / 70))
  local every = math.max(1, math.ceil((#daily - 1) / (fit - 1)))
  local used = 0
  for k = #daily, 1, -every do
    used = used + 1
    g.xLabels[used] = g.xLabels[used] or g:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local label = g.xLabels[used]
    label:ClearAllPoints()
    -- The first date starts at the chart's left edge, clear of the gold scale.
    if k == 1 then
      label:SetPoint("TOPLEFT", g, "TOPLEFT", (Point(k)), -PLOT_H - 2)
    else
      label:SetPoint("TOP", g, "TOPLEFT", (Point(k)), -PLOT_H - 2)
    end
    label:SetText(date("%b %d", daily[k].start))
    label:Show()
  end
  for i = used + 1, #g.xLabels do g.xLabels[i]:Hide() end
  g.bg:SetSize(plotW, PLOT_H)
  g:SetSize(AXIS_W + plotW, PLOT_H + DATE_H + 4)
  g:Show()
end

--- Call after GameTooltip:Show(): draws a pending chart across the tooltip's width.
function UI.FinishGraph()
  if not graph or not graph.pending then return end
  local daily = graph.pending
  graph.pending = nil
  local plotW = math.max(PLOT_W, (GameTooltip:GetWidth() or 0) - AXIS_W - 22)
  DrawGraph(graph, daily, plotW)
end

local FOOTER_BOXES = {
  { text = function()
      local listed = ns.Ledger.Owned()
      return ("Listed: %d for %s"):format(listed.count, ns.Money(listed.total))
    end,
    tooltip = function(tt)
      local listed, _, times = ns.Ledger.Owned()
      OwnedLines(tt, "Your Suffix Sniper buys on the AH", listed, "None listed.")
      AsOfLines(tt, times)
    end },
  { text = function()
      local _, pending = ns.Ledger.Owned()
      return ("Pending: %d for %s"):format(pending.count, ns.Money(pending.total))
    end,
    tooltip = function(tt)
      local _, pending, times = ns.Ledger.Owned()
      OwnedLines(tt, "Sold, gold on its way", pending, "Nothing waiting.")
      tt:AddLine("After the AH cut. The gold reaches your mailbox about an hour after the sale.", 0.7, 0.7, 0.7, true)
      AsOfLines(tt, times)
    end },
  { text = function()
      local st = ns.Ledger.Stats()
      return "Profit: " .. (st and Signed(st.all.profit) or "-")
    end,
    tooltip = function(tt)
      local st = ns.Ledger.Stats()
      tt:SetText("Suffix Sniper profit", 1, 1, 1)
      if not st then return end
      tt:AddDoubleLine("Today", Signed(st.today.profit), 1, 1, 1)
      tt:AddDoubleLine("Last 7 days", Signed(st.week.profit), 1, 1, 1)
      tt:AddDoubleLine(("All time (%d sold)"):format(st.all.sold), Signed(st.all.profit), 1, 1, 1)
      -- Over the last 7 days once there are 7 to go on; before that, all time.
      if st.days >= 7 then
        tt:AddDoubleLine("Average per day (last 7 days)", Signed(math.floor(st.week.profit / 7 + 0.5)), 1, 1, 1)
      else
        tt:AddDoubleLine(("Average per day (%d day%s)"):format(st.days, st.days == 1 and "" or "s"),
          Signed(math.floor(st.all.profit / st.days + 0.5)), 1, 1, 1)
      end
      AddGraph(tt, st.daily)
      tt:AddLine(" ")
      tt:AddDoubleLine("Sales", ns.Money(st.all.gross), 1, 0.82, 0, 1, 1, 1)
      tt:AddDoubleLine("AH cut", ns.Money(-st.all.cut), 1, 0.82, 0, 1, 1, 1)
      tt:AddDoubleLine("Bought for", ns.Money(-st.all.cost), 1, 0.82, 0, 1, 1, 1)
      tt:AddDoubleLine("Deposits lost", ns.Money(-st.all.lost), 1, 0.82, 0, 1, 1, 1)
      local d = st.all.disposed
      if d and d.count > 0 then
        tt:AddDoubleLine(("Vendored / disenchanted (%d)"):format(d.count),
          ("%s (%s vs cost)"):format(ns.Money(d.got), Signed(d.got - d.cost)), 1, 0.82, 0, 1, 1, 1)
      end
      -- By the character that sold, once more than one has.
      local named, chars = 0, {}
      for char in pairs(st.all.byChar or {}) do
        chars[#chars + 1] = char
        if char ~= "" then named = named + 1 end
      end
      if named > 1 then
        table.sort(chars)
        tt:AddLine(" ")
        tt:AddLine("By character (all time)", 1, 1, 1)
        for _, char in ipairs(chars) do
          local c = st.all.byChar[char]
          tt:AddDoubleLine(("  %s (%d sold)"):format(char == "" and "before v0.1.27" or ns.CharLabel(char), c.sold),
            Signed(c.profit), 0.8, 0.8, 0.8)
        end
      end
      tt:AddLine(" ")
      tt:AddDoubleLine(("Still holding (%d)"):format(st.heldCount), "cost " .. ns.Money(st.heldCost), 1, 0.82, 0, 1, 1, 1)
      local listed, pending = ns.Ledger.Owned()
      tt:AddDoubleLine("  listed", listed.count, 0.8, 0.8, 0.8, 1, 1, 1)
      if listed.count > 0 then
        -- Deposits to post everything listed now again, at your usual duration.
        local hours, total, loading = ns.settings.listHours, 0, 0
        for _, a in ipairs(listed.items) do
          local vendor = a.link and select(11, GetItemInfo(a.link))
          if vendor then total = total + ns.Logic.Deposit(vendor, hours) else loading = loading + 1 end
        end
        tt:AddDoubleLine(("    to relist them all for %dh"):format(hours),
          ns.Money(total) .. (loading > 0 and (" (+%d loading)"):format(loading) or ""), 0.8, 0.8, 0.8, 1, 1, 1)
      end
      tt:AddDoubleLine("  in bags, bank or mail", math.max(0, st.heldCount - listed.count), 0.8, 0.8, 0.8, 1, 1, 1)
      local liq = st.heldCount > 0 and ns.Ledger.Liquidation()
      if liq then
        tt:AddLine(" ")
        tt:AddLine("If you had to get rid of them", 1, 1, 1)
        tt:AddDoubleLine("  sold to a vendor", ns.Money(liq.vendor), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  disenchanted (TSM value)", liq.deKnown > 0 and ns.Money(liq.disenchant) or "no TSM data",
          0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  best of the two, each item", ns.Money(liq.best), 1, 0.82, 0, 1, 1, 1)
        if liq.missing > 0 then
          tt:AddLine(("  %d still loading; hover again in a moment."):format(liq.missing), 0.7, 0.7, 0.7, true)
        end
      end
      if pending.count > 0 then
        tt:AddLine(("Not yet counted: %d sold with the gold on its way (see Pending)."):format(pending.count), 0.7, 0.7, 0.7, true)
      end
      tt:AddLine("A sale counts once its gold reaches your mailbox.", 0.7, 0.7, 0.7, true)
    end },
}

-- Setting boxes at the top, in columns of up to two (col, row); span = both rows.
local function OnOff(on) return on and "|cff40ff40on|r" or "|cffff4040off|r" end
local SETTING_BOXES = {
  { function() return "TSM: " .. OnOff(ns.Pricing.HasTSM()) end, "TradeSkillMaster price data", col = 1, row = 1 },
  { function() return "Auctionator: " .. OnOff(ns.Pricing.HasAuctionator()) end, "Auctionator scans and price history", col = 1, row = 2 },
  { function() return "Price mode: " .. ns.settings.priceMode end, "/ssn mode blend, history, model or conservative", col = 2, row = 1 },
  { function()
      if not ns.Pricing.HasAuctionator() then return "Scan: own replicate" end
      return "Scan: " .. (ns.Scanner.UsesSummaryMode() and "summary" or "replicate")
    end, "Auctionator's full scan mode (its replicate scan option). Replicate: every listing's price,"
    .. " so sets show right after a scan; once per 15 minutes. Summary: cheapest price per item only;"
    .. " sets show after Find.", col = 2, row = 2 },
  { function() return "Min profit: " .. ns.Money(ns.settings.minProfit) end, "/ssn minprofit <gold>", col = 3, row = 1 },
  { function() return "Max buy: " .. (ns.settings.maxBuyout > 0 and ns.Money(ns.settings.maxBuyout) or "none") end, "/ssn maxbuy <gold> (0 = no cap)", col = 3, row = 2 },
  { function() return ("Min under: %d%%"):format(ns.settings.minDiscount * 100 + 0.5) end, "/ssn discount <percent>", col = 4, row = 1 },
  { function() return ("Markup: %d%%"):format(ns.settings.markup * 100 + 0.5) end, "/ssn markup <percent> (Auctionator Selling tab)", col = 4, row = 2 },
  { function()
      local r = ns.settings.minSaleRate
      return "Sale rate: " .. (r > 0 and ("%d%%"):format(r * 100 + 0.5) or "off")
    end, "/ssn salerate <percent> (0 = off): how often listings of the item sell (TSM)", col = 5, row = 1 },
  { function()
      local n = ns.settings.minSoldPerDay
      return "Min sold: " .. (n > 0 and (n .. "/day") or "off")
    end, "/ssn minsold <per day> (0 = off): sold per day region-wide (TSM)", col = 5, row = 2 },
  { function()
      local n = ns.settings.maxHeld or 0
      return "Max listing: " .. (n > 0 and n or "off")
    end, "/ssn maxlist <n> (0 = no limit): most of one exact item to hold, listed or in bags."
    .. " Items you already hold that many of are skipped. A set of cheap listings is still bought whole.", col = 6, row = 1 },
  { function() return "Max buy qty: " .. ns.settings.maxQty end,
    "/ssn maxqty <n>: most of one item to buy at once when buying out the cheapest listings", col = 6, row = 2 },
}

local function CreateMainFrame()
  local ah = AuctionHouseFrame
  frame = CreateFrame("Frame", "SuffixSniperFrame", ah)
  frame:SetPoint("TOPLEFT", ah, "TOPLEFT", 6, -26)
  frame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -6, 28)
  frame:SetFrameLevel(ah:GetFrameLevel() + 10)
  frame:EnableMouse(true)
  frame:Hide()
  ah.SuffixSniperFrame = frame

  -- The list sits in a native inset panel with the auction house's textured background;
  -- the auction house window's own background shows around it.
  local okInset, inset = pcall(CreateFrame, "Frame", nil, frame, "InsetFrameTemplate")
  if not okInset or not inset then inset = CreateFrame("Frame", nil, frame) end
  inset:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, LIST_TOP + 3)
  inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -4, LIST_BOTTOM - 4)
  local insetBg = inset:CreateTexture(nil, "BACKGROUND", nil, 1)
  insetBg:SetPoint("TOPLEFT", 3, -3)
  insetBg:SetPoint("BOTTOMRIGHT", -3, 3)
  SetAtlasOr(insetBg, "auctionhouse-background-index", 0.04, 0.04, 0.05, 0.95)
  frame.inset = inset

  -- Layer above the inset for the column dividers, and above that the rows.
  local lines = CreateFrame("Frame", nil, frame)
  lines:SetAllPoints()
  lines:SetFrameLevel(inset:GetFrameLevel() + 1)
  frame.lines = lines

  -- Setting boxes along the top, right of the character portrait (which overlaps the
  -- panel's top-left corner). The window title says "Suffix Sniper" while our tab is open.
  frame.settingBoxes = {}
  local colTop = {}
  for i, def in ipairs(SETTING_BOXES) do
    local box = MakeGoldBox(frame, def.span and 2 * BOX_HEIGHT + 2 or BOX_HEIGHT)
    if def.row == 1 then
      local left = colTop[def.col - 1]
      if left then
        box:SetPoint("TOPLEFT", left, "TOPRIGHT", 4, 0)
      else
        box:SetPoint("TOPLEFT", frame, "TOPLEFT", 64, BOX_TOP)
      end
      colTop[def.col] = box
    else
      box:SetPoint("TOPLEFT", colTop[def.col], "BOTTOMLEFT", 0, -2)
    end
    box.col = def.col
    box.getText = def[1]
    box:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:SetText(def[2], 1, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    box:SetScript("OnLeave", function() GameTooltip:Hide() end)
    frame.settingBoxes[i] = box
  end

  -- Column headers (click to sort) and the dividers between columns.
  frame.headers = {}
  local x = 0
  for i, col in ipairs(COLUMNS) do
    local h = MakeTab(frame, 19)
    h:SetPoint("TOPLEFT", frame, "TOPLEFT", 10 + x, HEADER_TOP)
    if col.fill then
      h:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10 - SCROLLBAR_SPACE, HEADER_TOP)
    else
      h:SetWidth(col.width)
    end
    h.text:ClearAllPoints()
    h.text:SetPoint("LEFT", 6, 0)
    h.text:SetPoint("RIGHT", -16, 0)
    h.text:SetJustifyH(col.justify)
    h.text:SetText(col.title)
    h.arrow = MakeSortArrow(h)
    h.arrow:SetPoint("RIGHT", -5, 0)
    h.key = col.key
    h:SetScript("OnClick", function()
      if sortKey == col.key then sortDesc = not sortDesc else sortKey, sortDesc = col.key, true end
      SortDeals()
      UI.Refresh()
    end)
    frame.headers[i] = h
    x = x + (col.width or 0)
    if not col.fill and i < #COLUMNS then
      local line = lines:CreateTexture(nil, "ARTWORK")
      line:SetColorTexture(0.45, 0.38, 0.22, 0.35)
      line:SetWidth(1)
      line:SetPoint("TOPLEFT", frame, "TOPLEFT", 10 + x, LIST_TOP)
      line:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10 + x, LIST_BOTTOM)
    end
  end

  rows = {}
  for i = 1, MAX_ROWS do
    rows[i] = CreateRow(frame, i)
    rows[i]:SetFrameLevel(lines:GetFrameLevel() + 1)
  end

  -- Blizzard's slim scrollbar (as in the native lists), driven by our offset.
  local okBar, bar = pcall(CreateFrame, "EventFrame", nil, frame, "WowTrimScrollBar")
  if okBar and bar then
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, LIST_TOP)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, LIST_BOTTOM)
    bar:SetFrameLevel(lines:GetFrameLevel() + 2)
    pcall(bar.RegisterCallback, bar, "OnScroll", function(_, percent)
      if frame.updatingBar then return end
      local maxOffset = math.max(0, #ns.deals - visibleRows)
      offset = math.floor((percent or 0) * maxOffset + 0.5)
      UI.Refresh()
    end, frame)
    frame.scrollBar = bar
  end

  frame:EnableMouseWheel(true)
  frame:SetScript("OnMouseWheel", function(_, delta)
    local maxOffset = math.max(0, #ns.deals - visibleRows)
    offset = math.min(maxOffset, math.max(0, offset - delta * 3))
    UI.Refresh()
  end)

  buttons = {}
  buttons.scan = CreateButton(frame, "Full Scan", 100, function() ns.Scanner.FullScan() end)
  buttons.scan:SetPoint("BOTTOMLEFT", 10, 8)
  buttons.analyze = CreateButton(frame, "Analyze", 90, function() ns.Scanner.Analyze() end)
  buttons.analyze:SetPoint("LEFT", buttons.scan, "RIGHT", 6, 0)
  -- The Buy click calls Buyer.Buy itself (defined when the addon loads), not a wrapper,
  -- so nothing created later can taint the purchase.
  buttons.buy = CreateButton(frame, "Buy", 160, ns.Buyer.Buy)
  buttons.buy:SetPoint("BOTTOMRIGHT", -10, 8)
  buttons.find = CreateButton(frame, "Find", 90, function() ns.Buyer.Find(selected) end)
  buttons.find:SetPoint("RIGHT", buttons.buy, "LEFT", -6, 0)

  frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.status:SetPoint("LEFT", buttons.analyze, "RIGHT", 10, 0)
  frame.status:SetPoint("RIGHT", buttons.find, "LEFT", -10, 0)
  frame.status:SetJustifyH("LEFT")
  frame.status:SetWordWrap(true)

  frame.empty = frame.lines:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  frame.empty:SetPoint("CENTER", frame.inset, "CENTER")
  frame.empty:SetWidth(500)
  frame.empty:SetText("No deals yet.\nRun a full scan here or with Auctionator; results show up automatically.\nType /ssn help for settings.")

  -- Listed / pending / profit for Suffix Sniper buys, beside the AH's gold display.
  -- They sit in one long bevelled bar running from the gold display's bracket to the right
  -- edge, like the bar the AH's own tabs show there.
  frame.footer = {}
  local money = ah.MoneyFrameBorder or ah.MoneyFrameInset
  local barHeight = money and money:GetHeight() > 0 and money:GetHeight() or 22
  -- A recessed inset like the gold display's own (MoneyFrameInset): same template, same
  -- background, its inner edges sloping down into it. It continues from the gold display.
  local moneyInset = ah.MoneyFrameInset or money
  local okFooter, footerBar = pcall(CreateFrame, "Frame", nil, frame, "InsetFrameTemplate")
  if not okFooter or not footerBar then footerBar = CreateFrame("Frame", nil, frame) end
  if moneyInset then
    footerBar:SetPoint("TOPLEFT", moneyInset, "TOPRIGHT", 0, 0)
    footerBar:SetPoint("BOTTOMLEFT", moneyInset, "BOTTOMRIGHT", 0, 0)
    -- Its background, copied from the gold display's inset.
    for _, r in ipairs({ moneyInset:GetRegions() }) do
      if r.IsObjectType and r:IsObjectType("Texture") and r:GetDrawLayer() == "BACKGROUND" then
        pcall(function()
          local bg = footerBar:CreateTexture(nil, "BACKGROUND", nil, -1)
          local atlas = r:GetAtlas()
          if atlas then bg:SetAtlas(atlas) else bg:SetTexture(r:GetTexture()) bg:SetTexCoord(r:GetTexCoord()) end
          bg:SetVertexColor(r:GetVertexColor())
          bg:SetHorizTile(r:GetHorizTile())
          bg:SetVertTile(r:GetVertTile())
          bg:SetAllPoints(footerBar)
          if footerBar.Bg then footerBar.Bg:Hide() end
        end)
        break
      end
    end
  else
    footerBar:SetSize(300, barHeight)
    footerBar:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 160, -4)
  end
  money = moneyInset
  -- The gold display's thin gold edge around the strip too (placed in Refresh, the same
  -- distance in from the inset's edges as the gold display's own).
  local goldEdge = MakeGoldBox(footerBar, barHeight, true)
  goldEdge:EnableMouse(false)
  goldEdge:SetAllPoints(footerBar)
  frame.footerEdge = goldEdge
  frame.footerBar, frame.footerMoney = footerBar, money
  -- The font the gold amount is written in (its first text found), for the readouts.
  local goldFont
  local function FindFont(f, depth)
    if goldFont or not f or depth > 4 then return end
    for _, r in ipairs({ f:GetRegions() }) do
      if r.IsObjectType and r:IsObjectType("FontString") and r:GetFont() then
        goldFont = { r:GetFont() }
        return
      end
    end
    for _, child in ipairs({ f:GetChildren() }) do FindFont(child, depth + 1) end
  end
  if ah.MoneyFrameBorder then pcall(FindFont, ah.MoneyFrameBorder, 0) end
  if not goldFont and ah.MoneyFrameInset then pcall(FindFont, ah.MoneyFrameInset, 0) end
  local prevBox
  for i, def in ipairs(FOOTER_BOXES) do
    local box = CreateFrame("Button", nil, footerBar)
    box:SetHeight(moneyInset and moneyInset:GetHeight() > 0 and moneyInset:GetHeight() or barHeight)
    box.text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    if goldFont then box.text:SetFont(goldFont[1], goldFont[2], goldFont[3]) end
    box.text:SetPoint("CENTER")
    if prevBox then
      box:SetPoint("LEFT", prevBox, "RIGHT", 0, 0)
      -- A faint divider between readouts.
      local line = box:CreateTexture(nil, "ARTWORK")
      line:SetColorTexture(0.55, 0.45, 0.26, 0.6)
      line:SetSize(1, barHeight - 10)
      line:SetPoint("LEFT", box, "LEFT", 0, 0)
    else
      box:SetPoint("LEFT", footerBar, "LEFT", 6, 0)
    end
    box.getText = def.text
    box:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      def.tooltip(GameTooltip)
      GameTooltip:Show()
      UI.FinishGraph()
    end)
    box:SetScript("OnLeave", function() GameTooltip:Hide() end)
    frame.footer[i] = box
    prevBox = box
  end

  frame:SetScript("OnShow", function()
    if ns.Ledger then ns.Ledger.Query() end
    UI.Refresh()
  end)
  -- Tick once a second while open, for the scan cooldown countdown.
  local sinceTick = 0
  frame:SetScript("OnUpdate", function(_, elapsed)
    sinceTick = sinceTick + elapsed
    if sinceTick >= 1 then
      sinceTick = 0
      UI.Refresh()
    end
  end)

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

--- A label without colour codes or icons, so "|cff4080ff+|r" reads as "+".
local function PlainLabel(text)
  if type(text) ~= "string" or (issecretvalue and issecretvalue(text)) then return nil end
  return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""))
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
    -- A real tab has a word for a label and can be seen: Waylaid shows an invisible "+"
    -- button in the row while its tab is selected, which isn't one.
    local text = PlainLabel(f.GetText and f:GetText())
    if not text or not text:match("%a") then return nil end
    local alpha = f.GetEffectiveAlpha and f:GetEffectiveAlpha()
    if alpha and not isSecret(alpha) and alpha < 0.05 then return nil end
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
-- They're also watched: another addon resizing or moving its own tab (Waylaid does when
-- its tab is selected) breaks the row, so it's checked and laid out again.
local hookedTabs = {}
local function HookRowTabs(tabs)
  for _, t in ipairs(tabs) do
    if t ~= tab and not hookedTabs[t] then
      hookedTabs[t] = true
      t:HookScript("OnClick", function()
        UI.HidePanel()
        C_Timer.After(0.05, function() if UI.QueueRepair then UI.QueueRepair() end end)
      end)
      for _, method in ipairs({ "SetPoint", "SetWidth", "SetSize", "ClearAllPoints" }) do
        hooksecurefunc(t, method, function() if UI.QueueRepair then UI.QueueRepair() end end)
      end
    end
  end
end

--[[ Tab row layout ------------------------------------------------------------------

  1. The first time the window has settled, before we touch anything, record the row in
     the order the other addons set it up (rowOrder), with our tab inserted before TSM.
  2. Every layout detaches all tabs except Buy, then anchors each tab to the one before it
     in that order. Every tab only points left, so no anchor loop can form, whatever the
     other addons did (Auctionator/Waylaid tabs may hang off TSM's tab, for example).
  3. That needs no tab positions - only label widths and the window's size - so it can
     run the instant the window opens, and again whenever the row is found disturbed.
---------------------------------------------------------------------------------------]]

local MIN_PADDING = 16 -- screen pixels around each label, in total
local rowOrder, rowGap
local natural, applied = {}, {} -- tab -> width before we touched it / width we last set
local placing = false

local function IndexOf(list, x)
  for i, v in ipairs(list) do if v == x then return i end end
  return nil
end

local function DescribeOrder()
  local labels = {}
  for i, t in ipairs(rowOrder) do labels[i] = TabLabel(t) end
  UI.debug.row = table.concat(labels, ", ")
end

local function CaptureOrder()
  local ah = AuctionHouseFrame
  local buy = ah.BuyTab or (ah.Tabs and ah.Tabs[1])
  local tabs = BottomTabs(ah)
  if #tabs < 2 or tabs[1] ~= buy then return false end
  local gap = (ScreenLeft(tabs[2]) - ScreenRight(tabs[1])) / tabs[2]:GetEffectiveScale()
  rowGap = math.max(-20, math.min(10, gap))
  local order = {}
  for _, t in ipairs(tabs) do
    if IsTSMTab(t) and not IndexOf(order, tab) then order[#order + 1] = tab end
    order[#order + 1] = t
    natural[t] = t:GetWidth()
  end
  if not IndexOf(order, tab) then order[#order + 1] = tab end
  rowOrder = order
  DescribeOrder()
  return true
end

--- Tabs another addon added after we recorded the order go just before ours.
--- (TSM's tab goes just after ours instead.)
local function AddNewTabs()
  for _, t in ipairs(BottomTabs(AuctionHouseFrame)) do
    if not IndexOf(rowOrder, t) then
      local mine = IndexOf(rowOrder, tab)
      table.insert(rowOrder, IsTSMTab(t) and mine + 1 or mine, t)
      natural[t] = t:GetWidth()
      DescribeOrder()
    end
  end
end

--[[ Remembering the order across reloads. Frames are recreated on every reload, so the
     order is saved by each tab's frame name (or its label when it has no name) and matched
     back to the new frames without reading positions, which are stale right as the window
     opens. That lets even the first open after a reload be laid out instantly. ]]

local rowOrderPartial = false

local function TabId(t)
  local name = t:GetName()
  if name then return name end
  local text = t.GetText and t:GetText()
  return text and ("text:" .. text) or nil
end

local function SaveOrder()
  local ids = {}
  for i, t in ipairs(rowOrder) do
    local id = TabId(t)
    if not id then return end
    ids[i] = id
  end
  ns.db.tabOrder = { ids = ids, gap = rowGap }
end

--- requireComplete: fail unless every saved tab exists right now (used while the window is
--- still opening, so a half-built row is never laid out).
local function ResolveSavedOrder(requireComplete)
  local saved = ns.db and ns.db.tabOrder
  if not saved or not saved.ids then return false end
  local ah = AuctionHouseFrame
  local buy = ah.BuyTab or (ah.Tabs and ah.Tabs[1])
  local isSecret = issecretvalue or function() return false end
  local byText -- label -> visible button, built only if a saved tab has no frame name
  local function FindByText(text)
    if not byText then
      byText = {}
      local f = EnumerateFrames()
      while f do
        pcall(function()
          if f:IsForbidden() or f:GetObjectType() ~= "Button" then return end
          local visible = f:IsVisible()
          if isSecret(visible) or not visible then return end
          local label = f:GetText()
          if isSecret(label) or type(label) ~= "string" then return end
          local h = f:GetHeight()
          if isSecret(h) or math.abs(h - buy:GetHeight()) > 8 then return end
          byText[label] = byText[label] or f
        end)
        f = EnumerateFrames(f)
      end
    end
    return byText[text]
  end

  local order, seen, missing = {}, {}, 0
  for _, id in ipairs(saved.ids) do
    local f
    if id:sub(1, 5) == "text:" then
      f = FindByText(id:sub(6))
    else
      f = _G[id]
      if type(f) ~= "table" or not f.IsVisible or not f:IsVisible() then f = nil end
    end
    -- Tabs that don't exist yet (an addon that adds its tab late) are skipped here and
    -- picked up by AddNewTabs once the window has settled.
    if f and not seen[f] then
      seen[f] = true
      order[#order + 1] = f
    else
      missing = missing + 1
    end
  end
  if order[1] ~= buy or not seen[tab] or #order < 3 then return false end
  if requireComplete and missing > 0 then return false end
  for _, t in ipairs(order) do natural[t] = natural[t] or t:GetWidth() end
  rowOrder, rowGap = order, saved.gap or 3
  -- If some saved tabs weren't there yet, try the saved order again on the settled pass
  -- so late tabs return to their own place rather than being added next to ours.
  rowOrderPartial = missing > 0
  DescribeOrder()
  return true
end

function UI.ResetTabOrder()
  if ns.db then ns.db.tabOrder = nil end
  rowOrder, rowOrderPartial = nil, false
end

--- A tab we lay out: shown, with a word for a label (not Waylaid's "+" button).
local function IsRowTab(t)
  if not t:IsShown() then return false end
  if t == tab then return true end
  local text = PlainLabel(t.GetText and t:GetText())
  return text ~= nil and text:match("%a") ~= nil
end

local function Layout()
  local ah = AuctionHouseFrame
  local order = {}
  for _, t in ipairs(rowOrder) do
    if IsRowTab(t) then order[#order + 1] = t end
  end
  local n = #order
  if n < 2 then return end

  -- Widths: natural widths if they fit; otherwise each label plus an even share of
  -- padding, so mostly-empty tabs like Buy and Sell give up the most room.
  local available = ScreenRight(ah) - ScreenLeft(order[1]) - 6
  local gapPx = rowGap * order[1]:GetEffectiveScale()
  local total = gapPx * (n - 1)
  for _, t in ipairs(order) do total = total + (natural[t] or t:GetWidth()) * t:GetEffectiveScale() end
  local widths = {}
  if total <= available then
    for i, t in ipairs(order) do widths[i] = natural[t] or t:GetWidth() end
    UI.debug.fit = ("row fits (%d of %d px)"):format(total, available)
  else
    local text, textTotal = {}, 0
    for i, t in ipairs(order) do
      text[i] = TextWidth(t)
      textTotal = textTotal + text[i]
    end
    local padding = math.max(MIN_PADDING, (available - textTotal - gapPx * (n - 1)) / n)
    for i, t in ipairs(order) do
      local w = math.floor((text[i] + padding) / t:GetEffectiveScale() + 0.5)
      if w > 300 then
        UI.debug.fit = "skipped: computed tab width looked wrong"
        return
      end
      widths[i] = w
    end
    UI.debug.fit = ("narrowed %d tabs to fit %d px (padding %d px each)"):format(n, available, padding)
  end

  placing = true
  for i = 2, n do order[i]:ClearAllPoints() end
  for i = 1, n do
    local t = order[i]
    SetTabWidth(t, widths[i])
    applied[t] = t:GetWidth()
    if i > 1 then
      local ok = pcall(t.SetPoint, t, "LEFT", order[i - 1], "RIGHT", rowGap, 0)
      if not ok then t:SetPoint("TOPLEFT", ah, "BOTTOMLEFT", 20, 2) end
    end
  end
  placing = false
  local mine = IndexOf(order, tab)
  UI.debug.anchor = mine and mine > 1 and TabLabel(order[mine - 1]) or "?"
end

--- True if the row still looks the way Layout left it: one anchor per tab (except Buy),
--- the widths we set, and tabs running left to right without overlapping.
local function RowIntact()
  if not rowOrder then return true end
  local prevRight
  local first = true
  for _, t in ipairs(rowOrder) do
    if IsRowTab(t) then
      if not first and t:GetNumPoints() ~= 1 then return false end
      first = false
      if applied[t] and math.abs(t:GetWidth() - applied[t]) > 1 then return false end
      local l, r = ScreenLeft(t), ScreenRight(t)
      if prevRight and l and l < prevRight - 25 * t:GetEffectiveScale() then return false end
      -- A gap: a tab moved away from the one before it.
      if prevRight and l and l > prevRight + (rowGap + 6) * t:GetEffectiveScale() then return false end
      prevRight = r
    end
  end
  return true
end

--- quick = true right as the window opens: positions read then are stale, so only reapply
--- the recorded order; recording it and picking up new tabs waits until it has settled.
--- quick = true while the window may still be settling: only lay out a known order (from
--- this session or saved from an earlier one). Learning the order from the live row, and
--- picking up late tabs, waits for a settled pass.
local function PlaceTab(quick)
  if not AHOnScreen() then return false end
  if rowOrder and rowOrderPartial and not quick then
    rowOrder = nil -- re-resolve now that late tabs should exist
  end
  if not rowOrder then
    local ok, resolved = pcall(ResolveSavedOrder, quick)
    if not (ok and resolved) then
      if quick or not CaptureOrder() then return false end
    end
  end
  if not quick then AddNewTabs() end
  pcall(HookRowTabs, rowOrder)
  local ok, err = pcall(Layout)
  placing = false
  if not ok then UI.debug.fit = "error: " .. tostring(err) end
  if ok and not quick then pcall(SaveOrder) end
  return true
end

--- Our tab should have exactly one anchor and a tab-sized width. Anything else means some
--- other code moved or stretched it.
local function TabLooksWrong()
  return tab:GetNumPoints() ~= 1 or (tab:GetWidth() or 0) > 300 or not RowIntact()
end

-- If anything other than PlaceTab moves or resizes our tab, put it back on the next frame.
local repairQueued = false
local recentRepairs = {}
local function QueueRepair()
  if placing or repairQueued then return end
  repairQueued = true
  C_Timer.After(0, function()
    repairQueued = false
    if tab and TabLooksWrong() then
      -- If another addon keeps undoing it, give up for a moment rather than fight it.
      local now = GetTime()
      while recentRepairs[1] and now - recentRepairs[1] > 2 do table.remove(recentRepairs, 1) end
      if #recentRepairs >= 10 then
        UI.debug.fit = "repairs paused: another addon keeps changing the tabs"
        return
      end
      recentRepairs[#recentRepairs + 1] = now
      UI.debug.repairs = (UI.debug.repairs or 0) + 1
      PlaceTab()
    end
  end)
end

UI.QueueRepair = QueueRepair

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
  natural[tab] = tab:GetWidth()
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

-- For a few seconds after the window opens, keep trying to lay out the row: after a reload,
-- other addons create their tabs a moment after the window appears, and the full saved
-- order can only be matched once they exist. Checking every couple of frames catches them
-- as they appear, usually before they are drawn.
local poller = CreateFrame("Frame")
poller:Hide()
poller:SetScript("OnUpdate", function(self, elapsed)
  self.elapsed = self.elapsed + elapsed
  self.sinceTry = self.sinceTry + elapsed
  if self.elapsed > 3 or not tab then self:Hide() return end
  if self.sinceTry < 0.03 then return end
  self.sinceTry = 0
  if PlaceTab(true) then
    -- Laid out; repeat a couple more times in case something resets the tabs right after.
    self.done = self.done + 1
    if self.done >= 3 then self:Hide() end
  end
end)

local function StartPoller()
  poller.elapsed, poller.sinceTry, poller.done = 0, 1, 0
  poller:Show()
end

local function Check()
  local onScreen = AHOnScreen()
  if onScreen and tab and wasOnScreen and not placing and TabLooksWrong() then
    UI.debug.repairs = (UI.debug.repairs or 0) + 1
    PlaceTab()
  end
  if onScreen and not wasOnScreen then
    if not tab then Setup() end
    -- Instantly, and as soon as every saved tab exists (StartPoller), lay out the known
    -- order; then again once the window has settled, which also learns the order the
    -- first time and picks up tabs that weren't in the saved order.
    if tab then PlaceTab(true) end
    StartPoller()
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

--- Lists the textures drawn in the strip right of the gold display (run it on a native
--- tab such as Sell), so the Sniper tab's bottom bar can copy them.
function UI.DebugBar()
  local ah = AuctionHouseFrame
  local money = MoneyBorder()
  if not ah or not money or not money:GetRight() then return ns.Print("Open the auction house first.") end
  local left, top, bottom = money:GetRight() - 20, money:GetTop() + 12, money:GetBottom() - 4
  local seen, lines = {}, {}
  local function Scan(f, depth)
    if depth > 8 or seen[f] then return end
    seen[f] = true
    if f.IsVisible and f:IsVisible() and f ~= frame then
      for _, r in ipairs({ f:GetRegions() }) do
        if r.IsObjectType and r:IsObjectType("Texture") and r:IsVisible() then
          local l, rt, t, b = r:GetLeft(), r:GetRight(), r:GetTop(), r:GetBottom()
          if l and rt and t and b and rt > left and t <= top and b >= bottom and t - b < 40 then
            local atlas = r:GetAtlas()
            lines[#lines + 1] = ("%s | %s | %dx%d at %d,%d | layer %s"):format(f:GetDebugName() or "?",
              atlas or tostring(r:GetTexture() or "?"), rt - l + 0.5, t - b + 0.5, l - money:GetRight() + 0.5,
              t - money:GetTop() + 0.5, (r:GetDrawLayer()))
          end
        end
      end
      for _, c in ipairs({ f:GetChildren() }) do pcall(Scan, c, depth + 1) end
    end
  end
  pcall(Scan, ah, 0)
  ns.Print(("%d textures in the bottom strip:"):format(#lines))
  for _, l in ipairs(lines) do ns.Print("  " .. l) end
end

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
    if UI.debug.goldPieces then ns.Print("Box border pieces:", table.concat(UI.debug.goldPieces, "; ")) end
    ns.Print(("Tab anchors: %d, repairs this session: %d"):format(tab:GetNumPoints(), UI.debug.repairs or 0))
  end
  ns.Print("Panel:", frame and "created" or "not created")
  ns.Print("Last error:", UI.debug.error or "none")
  ns.Print("TSM:", ns.Pricing.HasTSM() and "found" or "not found", " Auctionator:", ns.Pricing.HasAuctionator() and "found" or "not found")
  ns.Print("Game interface version:", select(4, GetBuildInfo()))
  local S = ns.Scanner
  ns.Print("Full scan: last data received", S.lastDataAt and (math.floor((GetServerTime() - S.lastDataAt) / 60) .. " min ago") or "not this session",
    "- cooldown left", S.Clock(S.CooldownLeft()),
    "- auctions held by the game now", C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems() or "?",
    "- waiting:", S.waitingSince and (math.floor(GetTime() - S.waitingSince) .. "s") or "no")
  ns.Print("Scan source:", S.ModeLabel(), "- listening to Auctionator:", S.auctionatorHooked and "yes" or ("no " .. (S.auctionatorError or "")),
    "- Auctionator scan running:", S.auctionatorScan or "no")
  if ns.Buyer.Debug then ns.Buyer.Debug() end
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
  -- Boxes in a column share the widest one's width.
  local colWidth = {}
  for _, box in ipairs(frame.settingBoxes) do
    box.text:SetText(box.getText())
    colWidth[box.col] = math.max(colWidth[box.col] or 0, box.text:GetStringWidth() + 18)
  end
  for _, box in ipairs(frame.settingBoxes) do box:SetWidth(colWidth[box.col]) end
  for _, box in ipairs(frame.footer) do
    box.text:SetText(box.getText())
    box:SetWidth(box.text:GetStringWidth() + 24)
  end
  -- The bar runs to the right edge of the panel.
  local bar, money = frame.footerBar, frame.footerMoney
  if bar and money and money:GetRight() and frame:GetRight() then
    bar:SetWidth(math.max(50, frame:GetRight() - money:GetRight() - 6))
    -- Gold edge: inset from the bar as the gold display's edge is from its inset.
    local edge, border = frame.footerEdge, AuctionHouseFrame and AuctionHouseFrame.MoneyFrameBorder
    if edge and border and border:GetLeft() and money:GetLeft() then
      edge:ClearAllPoints()
      edge:SetPoint("TOPLEFT", bar, "TOPLEFT", border:GetLeft() - money:GetLeft(), border:GetTop() - money:GetTop())
      edge:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -(money:GetRight() - border:GetRight()),
        border:GetBottom() - money:GetBottom())
    end
    -- Readouts centred in the bar.
    local total = 0
    for _, box in ipairs(frame.footer) do total = total + box:GetWidth() end
    local first = frame.footer[1]
    if first then
      first:ClearAllPoints()
      first:SetPoint("LEFT", bar, "LEFT", math.max(6, (bar:GetWidth() - total) / 2), 0)
    end
  end
  -- Sort arrow on the sorted column only (name/price/note sort by Under %).
  local shownKey = sortKey
  if shownKey == "name" or shownKey == "source" or shownKey == "note" then shownKey = "discount" end
  for _, h in ipairs(frame.headers) do
    h.arrow:SetShown(h.key == shownKey)
    h.arrow:SetRotation(sortDesc and math.pi or 0)
  end

  local deals = ns.deals
  if selected then
    local still = false
    for _, d in ipairs(deals) do if d == selected then still = true break end end
    if not still then selected = nil end
  end
  -- As many rows as fit in the panel.
  visibleRows = math.max(1, math.min(MAX_ROWS, math.floor((frame:GetHeight() + LIST_TOP - LIST_BOTTOM) / ROW_HEIGHT)))
  offset = math.min(offset, math.max(0, #deals - visibleRows))
  if frame.scrollBar then
    local maxOffset = math.max(0, #deals - visibleRows)
    frame.updatingBar = true
    pcall(function()
      frame.scrollBar:SetVisibleExtentPercentage(#deals > 0 and math.min(1, visibleRows / #deals) or 1)
      frame.scrollBar:SetPanExtentPercentage(maxOffset > 0 and 1 / maxOffset or 1)
      frame.scrollBar:SetScrollPercentage(maxOffset > 0 and offset / maxOffset or 0)
    end)
    frame.updatingBar = false
  end
  for i, row in ipairs(rows) do
    local d = i <= visibleRows and deals[i + offset] or nil
    row.deal = d
    if d then
      local icon = d.itemID and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(d.itemID)
      row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
      row.cells[1]:SetText(d.display or d.link)
      row.cells[2]:SetText(ns.Money(d.buyout))
      row.cells[3]:SetText(ns.Money(d.resale or d.value))
      row.cells[4]:SetText(ns.Money(d.profit))
      row.cells[5]:SetText(("%d%%"):format(d.discount * 100))
      row.cells[6]:SetText(SOURCE_LABEL[d.source] or d.source or "")
      row.cells[7]:SetText(NoteFor(d))
      row.selectedTex:SetShown(d == selected)
      row.soldTex:SetShown((d.soldCount or 0) > 0)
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
  local label = "Buy"
  if ready then
    local d = B.deal
    if d.plan and (d.setCount or 1) > 1 then
      label = ("Buy %d/%d %s"):format((d.owned or 0) + 1, d.setCount, ns.Money(B.result.buyoutAmount))
    else
      label = "Buy " .. ns.Money(B.result.buyoutAmount)
    end
  end
  buttons.buy:SetText(label)
  local S = ns.Scanner
  local cooldown = S.CooldownLeft()
  local busy = S.waitingSince ~= nil or S.analysing or S.auctionatorScan ~= nil
  buttons.scan:SetEnabled(S.CanFullScan() and cooldown == 0 and not busy)
  buttons.scan:SetText(cooldown > 0 and not busy and ("Full Scan (" .. S.Clock(cooldown) .. ")") or "Full Scan")
  buttons.analyze:SetEnabled(not busy)
end
