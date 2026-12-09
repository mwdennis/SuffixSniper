std = "lua51"
max_line_length = false
exclude_files = { ".release/", ".luarocks/", "lua_modules/" }
ignore = {
  "212", -- unused argument
}

globals = {
  "SuffixSniperDB",
  "AuctionHouseFrame", -- we attach our panel to it as a display-mode frame
  "SLASH_SUFFIXSNIPER1", "SLASH_SUFFIXSNIPER2", "SlashCmdList",
}

read_globals = {
  "Auctionator", "TSM_API",
  "C_AuctionHouse", "C_Item", "C_Timer", "Enum", "SOUNDKIT",
  "CreateFrame", "EnumerateFrames", "GameTooltip", "ItemRefTooltip", "TooltipDataProcessor", "date", "GetInboxNumItems", "GetInboxInvoiceInfo", "GetInboxHeaderInfo", "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT", "GetTradePlayerItemLink", "GetTargetTradeMoney", "ERR_TRADE_COMPLETE", "GetBuildInfo", "GetDetailedItemLevelInfo", "GetItemInfo", "GetMoney", "C_Container", "C_Spell", "GetNumLootItems", "GetLootSlotLink", "GetLootSlotInfo",
  "GetMoneyString", "GetServerTime", "GetTime", "time", "PanelTemplates_DeselectTab", "PanelTemplates_SelectTab", "PanelTemplates_SetNumTabs", "PanelTemplates_SetTab",
  "PanelTemplates_TabResize", "PlaySound", "UIParent", "UnitName", "GetRealmName", "geterrorhandler", "hooksecurefunc", "issecretvalue", "wipe",
}

files["spec/"] = { std = "+busted" }
