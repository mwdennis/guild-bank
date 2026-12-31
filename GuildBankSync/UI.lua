-- The officer window: your claimed requests, and one button for the next step of each.
local _, ns = ...
local Logic = ns.Logic

local UI = {}
ns.UI = UI

local WIDTH, HEIGHT, PAD = 400, 440, 12
local window, content, status, empty
local cards = {}

local QUALITY = { [0] = "9d9d9d", "ffffff", "1eff00", "3f8fe8", "b565f0", "ff8000" }

local function ItemLine(i)
  local state = ""
  if i.delivered >= i.qty then state = "|cff4cc38aDelivered|r"
  elseif i.delivered > 0 then state = ("|cffaaaaaa%d of %d delivered|r"):format(i.delivered, i.qty)
  elseif i.pulled >= i.qty then state = "|cff6cb2ffIn your bags|r"
  elseif i.pulled > 0 then state = ("|cffaaaaaa%d of %d taken out|r"):format(i.pulled, i.qty) end
  return ("%dx |cff%s%s|r"):format(i.qty, QUALITY[i.quality or 1] or "ffffff", i.name or "?"), state
end

--- What this officer can do for a request right here, right now.
local function NextStep(r)
  local toPull, toGive = false, false
  for _, i in ipairs(r.items) do
    toPull = toPull or i.pulled < i.qty
    toGive = toGive or i.pulled > i.delivered
  end
  local partner = ns.Deliver.TradingWith()
  if partner and Logic.NormalName(partner) == Logic.NormalName(r.to) then return "Fill trade", ns.Deliver.FillTrade end
  if ns.Bank.open and toPull then
    if ns.Bank.scanning then return "Reading bank" end
    return "Take from bank", ns.Deliver.TakeFromBank
  end
  if ns.Deliver.mailOpen and toGive then return "Fill mail", ns.Deliver.FillMail end
  return nil, nil, toPull and "Take the items out at the guild bank." or ("Mail or trade the items to %s."):format(r.to)
end

local function Text(parent, font, width)
  local t = parent:CreateFontString(nil, "OVERLAY", font)
  t:SetJustifyH("LEFT")
  if width then t:SetWidth(width) end
  return t
end

local function Card(n)
  if cards[n] then return cards[n] end
  local c = CreateFrame("Frame", nil, content)
  c.bg = c:CreateTexture(nil, "BACKGROUND")
  c.bg:SetAllPoints()
  c.bg:SetColorTexture(1, 1, 1, 0.05)
  c.title = Text(c, "GameFontNormal")
  c.title:SetPoint("TOPLEFT", 10, -10)
  c.body = Text(c, "GameFontHighlight")
  c.body:SetSpacing(4)
  c.body:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -8)
  c.state = Text(c, "GameFontHighlight")
  c.state:SetJustifyH("RIGHT")
  c.state:SetSpacing(4)
  c.state:SetPoint("TOP", c.body, "TOP")
  c.state:SetPoint("RIGHT", c, "RIGHT", -10, 0)
  c.note = Text(c, "GameFontDisable", WIDTH - 80)
  c.note:SetPoint("TOPLEFT", c.body, "BOTTOMLEFT", 0, -8)
  c.button = CreateFrame("Button", nil, c, "UIPanelButtonTemplate")
  c.button:SetSize(130, 24)
  c.button:SetPoint("BOTTOMLEFT", 10, 10)
  cards[n] = c
  return c
end

local function Build()
  window = CreateFrame("Frame", "GuildBankSyncWindow", UIParent, "BasicFrameTemplateWithInset")
  window:SetSize(WIDTH, HEIGHT)
  window:SetPoint("RIGHT", -60, 0)
  window:SetMovable(true)
  window:SetClampedToScreen(true)
  window:EnableMouse(true)
  window:RegisterForDrag("LeftButton")
  window:SetScript("OnDragStart", window.StartMoving)
  window:SetScript("OnDragStop", window.StopMovingOrSizing)
  if window.TitleText then window.TitleText:SetText("Guild bank requests") end
  tinsert(UISpecialFrames, "GuildBankSyncWindow") -- Escape closes it

  local scroll = CreateFrame("ScrollFrame", nil, window, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", PAD, -34)
  scroll:SetPoint("BOTTOMRIGHT", -34, 62)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(WIDTH - 50, 1)
  scroll:SetScrollChild(content)

  empty = Text(content, "GameFontHighlight", WIDTH - 80)
  empty:SetPoint("TOPLEFT", 10, -10)
  empty:SetSpacing(4)

  status = Text(window, "GameFontDisableSmall", WIDTH - 140)
  status:SetPoint("BOTTOMLEFT", PAD + 4, 18)
  local reload = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
  reload:SetSize(90, 24)
  reload:SetPoint("BOTTOMRIGHT", -14, 14)
  reload:SetText("Sync now")
  reload:SetScript("OnClick", function() ReloadUI() end)
  reload:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Reloads your interface, which is when the game saves data for the website and reads new requests.", nil, nil, nil, nil, true)
    GameTooltip:Show()
  end)
  reload:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function StatusText()
  if not ns.inbox.guild then return "Not connected yet. Run the Guild Bank Sync app on this PC." end
  local open, unsent = #(ns.inbox.open or {}), ns.UnsentCount()
  local parts = { ("Requests as of %s."):format(date("%H:%M", ns.inbox.at)) }
  if open > 0 then parts[#parts + 1] = ("%d waiting to be claimed on the website or Discord."):format(open) end
  if unsent > 0 then parts[#parts + 1] = ("%d %s not sent yet."):format(unsent, unsent == 1 and "action" or "actions") end
  return table.concat(parts, " ")
end

function UI.Refresh()
  if not window or not window:IsShown() then return end
  local requests, y = ns.Requests(), 0
  for n, r in ipairs(requests) do
    local c, lines, states = Card(n), {}, {}
    for k, i in ipairs(r.items) do lines[k], states[k] = ItemLine(i) end
    c.title:SetText(("#%d for %s"):format(r.id, r.to))
    c.body:SetText(table.concat(lines, "\n"))
    c.state:SetText(table.concat(states, "\n"))
    local label, fn, hint = NextStep(r)
    local note = {}
    if r.note and r.note ~= "" then note[1] = "\"" .. r.note:gsub("|", "||") .. "\"" end
    if hint then note[#note + 1] = hint end
    c.note:SetText(table.concat(note, "\n"))
    c.button:SetShown(label ~= nil)
    c.button:SetText(label or "")
    c.button:SetEnabled(fn ~= nil and not ns.Deliver.IsBusy())
    c.button:SetScript("OnClick", function() if fn then fn(r.id) end end)
    local height = 10 + c.title:GetStringHeight() + 8 + c.body:GetStringHeight() + 10
      + (#note > 0 and c.note:GetStringHeight() + 8 or 0) + (label and 32 or 0)
    c:SetSize(WIDTH - 54, height)
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", 0, -y)
    c:Show()
    y = y + height + 8
  end
  for n = #requests + 1, #cards do cards[n]:Hide() end
  content:SetHeight(math.max(1, y))
  empty:SetShown(#requests == 0)
  empty:SetText("You haven't claimed any requests.\n\nClaim one on Discord or the website, then press Sync now.")
  status:SetText(StatusText())
end

function UI.Show()
  if not window then Build() end
  window:Show()
  UI.Refresh()
end

--- Opens by itself at the bank, a mailbox or a trade, but only if there's something to do there.
function UI.AutoShow(tradePartner)
  for _, r in ipairs(ns.Requests()) do
    if not tradePartner or Logic.NormalName(r.to) == Logic.NormalName(tradePartner) then return UI.Show() end
  end
  UI.Refresh()
end

function GuildBankSync_Toggle()
  if window and window:IsShown() then window:Hide() else UI.Show() end
end

SLASH_GUILDBANKSYNC1, SLASH_GUILDBANKSYNC2 = "/gbs", "/guildbanksync"
SlashCmdList.GUILDBANKSYNC = function(text)
  local command = strtrim(text or ""):lower()
  if command == "minimap" then
    ns.Print(ns.Minimap.Toggle() and "Minimap button shown." or "Minimap button hidden. Type /gbs minimap to bring it back.")
  elseif command == "" then
    GuildBankSync_Toggle()
  else
    ns.Print("Type /gbs to open your requests, or /gbs minimap to show or hide the minimap button.")
  end
end

ns.On("PLAYER_LOGIN", function()
  local claimed, open = #ns.Requests(), #(ns.inbox.open or {})
  if claimed + open > 0 then
    ns.Print(("%d claimed by you, %d waiting for an officer. Type /gbs to open."):format(claimed, open))
  end
end)
