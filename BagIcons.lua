-- A small icon in the lower right corner of items in your bags that the cut-your-losses
-- advice says to vendor (gold coin) or disenchant (disenchant icon) rather than relist.
-- Same decision as the item tooltip (ns.CutLossesFor). With several copies of one item
-- and only some to get rid of ("2 of your 3"), that many copies are marked, in bag order.
-- Works with Bagnon (its item buttons) and Blizzard's own bags.
local _, ns = ...
local Logic = ns.Logic
local BagIcons = {}
ns.BagIcons = BagIcons

local ICONS = {
  vendor = "Interface\\MoneyFrame\\UI-GoldIcon",
  disenchant = "Interface\\Icons\\INV_Enchant_Disenchant",
}
local BAG_MIN, BAG_MAX = 0, 5
local tracked = setmetatable({}, { __mode = "k" }) -- buttons we've drawn on

-- Rank of each bag slot among copies of the same item (1 = first in bag order).
local ranks
local function Ranks()
  if ranks then return ranks end
  ranks = {}
  local seen = {}
  for bag = BAG_MIN, BAG_MAX do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local link = C_Container.GetContainerItemLink(bag, slot)
      local name = link and Logic.NameFromLink(link)
      if name then
        seen[name] = (seen[name] or 0) + 1
        ranks[bag .. ":" .. slot] = seen[name]
      end
    end
  end
  return ranks
end

local function Marker(button)
  if button.SuffixSniperMarker then return button.SuffixSniperMarker end
  local marker = button:CreateTexture(nil, "OVERLAY", nil, 7)
  marker:SetSize(14, 14)
  marker:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
  marker:Hide()
  button.SuffixSniperMarker = marker
  return marker
end

local function UpdateButton(button, bag, slot)
  if not button or not button.CreateTexture then return end
  tracked[button] = { bag, slot }
  local marker = Marker(button)
  marker:Hide()
  if not ns.settings or ns.settings.bagIcons == false then return end
  if type(bag) ~= "number" or type(slot) ~= "number" or bag < BAG_MIN or bag > BAG_MAX or slot <= 0 then return end
  local link = C_Container.GetContainerItemLink(bag, slot)
  if not link then return end
  local v = ns.CutLossesFor and ns.CutLossesFor(link)
  if not v or v.cutCount <= 0 then return end
  local rank = Ranks()[bag .. ":" .. slot] or 1
  if rank > v.cutCount then return end
  marker:SetTexture(ICONS[v.how] or ICONS.vendor)
  marker:Show()
end

function BagIcons.Refresh()
  ranks = nil
  if ns.ClearCutLossesCache then ns.ClearCutLossesCache() end
  for button, where in pairs(tracked) do
    if button:IsShown() then pcall(UpdateButton, button, where[1], where[2]) end
  end
end

-- Bagnon: its item buttons redraw through Item:Update.
local hookedBagnon = false
local function HookBagnon()
  local Bagnon = _G.Bagnon
  if hookedBagnon or not Bagnon or not Bagnon.Item or type(Bagnon.Item.Update) ~= "function" then return end
  hooksecurefunc(Bagnon.Item, "Update", function(button)
    local okBag, bag = pcall(button.GetBag, button)
    local okSlot, slot = pcall(button.GetID, button)
    if okBag and okSlot then pcall(UpdateButton, button, bag, slot) end
  end)
  hookedBagnon = true
end

-- Blizzard's bags: each bag frame redraws its items through UpdateItems.
local hookedFrames = {}
local function UpdateFrame(frame)
  if not frame.EnumerateValidItems then return end
  for _, button in frame:EnumerateValidItems() do
    local bag = button.GetBagID and button:GetBagID()
    pcall(UpdateButton, button, bag, button:GetID())
  end
end
local function HookBlizzard()
  local frames = {}
  if _G.ContainerFrameCombinedBags then frames[#frames + 1] = _G.ContainerFrameCombinedBags end
  if _G.ContainerFrameContainer and _G.ContainerFrameContainer.ContainerFrames then
    for _, frame in ipairs(_G.ContainerFrameContainer.ContainerFrames) do frames[#frames + 1] = frame end
  end
  for _, frame in ipairs(frames) do
    if not hookedFrames[frame] and frame.UpdateItems then
      hookedFrames[frame] = true
      hooksecurefunc(frame, "UpdateItems", function(f) pcall(UpdateFrame, f) end)
      frame:HookScript("OnShow", function(f) C_Timer.After(0, function() pcall(UpdateFrame, f) end) end)
    end
  end
end

ns.On("ADDON_LOADED", function(name)
  if name == "Bagnon" then HookBagnon() end
end)
ns.On("PLAYER_LOGIN", function()
  HookBagnon()
  HookBlizzard()
end)
-- Bags change, mail comes in (an expiry changes the advice), auctions update: look again.
ns.On("BAG_UPDATE_DELAYED", function() C_Timer.After(0.2, BagIcons.Refresh) end)
ns.On("MAIL_INBOX_UPDATE", function() C_Timer.After(2, BagIcons.Refresh) end)
