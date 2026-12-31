std = "lua51"
max_line_length = false
exclude_files = { "GuildBankSync/Libs/" }
ignore = {
  "212", -- unused argument
}

globals = {
  "GuildBankSyncDB", "GuildBankSync_Toggle",
  "SLASH_GUILDBANKSYNC1", "SLASH_GUILDBANKSYNC2", "SlashCmdList", "StaticPopupDialogs",
}

read_globals = {
  "ATTACHMENTS_MAX_SEND", "AutoStoreGuildBankItem", "C_Container", "C_EncodingUtil", "C_Item", "C_Timer", "ClearCursor",
  "ClickSendMailItemButton", "ClickTradeButton", "CreateFrame", "CursorHasItem", "DEFAULT_CHAT_FRAME", "ERR_TRADE_COMPLETE", "Enum",
  "GameTooltip", "GetGuildBankItemInfo", "GetGuildBankItemLink", "GetGuildBankTabInfo", "GetGuildBankTransaction", "GetGuildInfo",
  "GetNumGuildBankTabs", "GetNumGuildBankTransactions", "GetSendMailItem", "GetSendMailItemLink", "GetServerTime", "GetTime",
  "GetTradePlayerItemInfo", "GetTradePlayerItemLink", "HasSendMailItem", "LibStub", "MailFrameTab_OnClick", "NUM_BAG_SLOTS",
  "NUM_TOTAL_EQUIPPED_BAG_SLOTS", "OKAY", "QueryGuildBankLog", "QueryGuildBankTab", "ReloadUI", "SendMailNameEditBox", "SendMailSubjectEditBox",
  "SplitGuildBankItem", "StaticPopup_Show", "UIParent", "UISpecialFrames", "UNKNOWN", "UnitName", "date", "hooksecurefunc", "issecretvalue", "strtrim", "tinsert",
}

files["spec/"] = { ignore = { "212", "431", "432" } } -- the pretend game reuses short names
