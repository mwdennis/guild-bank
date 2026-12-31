-- Notices bank items you mail or trade, and does the clicking for "Take from bank",
-- "Fill mail" and "Fill trade". You always press Send or Trade yourself.
local _, ns = ...
local Logic = ns.Logic

local Deliver = {}
ns.Deliver = Deliver

local MAX_TRADE = 6

-- ---------- Recording deliveries ----------

-- Offered after a delivery, because the website only hears about it when the interface reloads.
StaticPopupDialogs["GUILDBANKSYNC_RELOAD"] = {
  text = "%s\n\nReload your interface now to update the website?%s",
  button1 = OKAY,
  button2 = "Later",
  OnAccept = function() ReloadUI() end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}

--- `what` says what was delivered. Mentions requests whose items are still in your bags, so
--- one reload can cover them all.
local function OfferReload(what)
  local waiting = 0
  for _, r in ipairs(ns.Requests()) do
    for _, i in ipairs(r.items) do
      if i.pulled > i.delivered then waiting = waiting + 1; break end
    end
  end
  local more = ""
  if waiting > 0 then
    more = ("\n\nYou still have items to deliver for %d %s. You can finish first and reload once at the end."):format(
      waiting, waiting == 1 and "request" or "requests")
  end
  StaticPopup_Show("GUILDBANKSYNC_RELOAD", what, more)
end

--- given: { [key] = count }. Only bank items are recorded, never your own things.
local function RecordDelivery(kind, to, given, cod)
  if not to or to == "" or not ns.InOurGuild() then return end
  local held, told, recorded = ns.Held(), {}, false
  for key, n in pairs(given) do
    local alloc, shared = Logic.Allocate(ns.Requests(), key, n, "deliver", to, Deliver.lastId)
    local mine = held[key]
    local count = math.min(n, math.max(shared, mine and mine.n or 0))
    if count > 0 then
      if mine then
        mine.n = mine.n - count
        if mine.n <= 0 then held[key] = nil end
      end
      ns.Record({ type = kind, to = to, key = key, count = count, tab = mine and mine.tab, alloc = alloc, cod = cod })
      recorded = true
      cod = nil -- one payment per mail, so note it once
      for _, a in ipairs(alloc) do told[a.req] = true end
    end
  end
  if not recorded then return end
  local lines = {}
  for id in pairs(told) do
    local left = false
    for _, r in ipairs(ns.Requests()) do left = left or r.id == id end
    lines[#lines + 1] = (left and "Part of request #%d delivered to %s." or "Request #%d delivered to %s."):format(id, to)
  end
  table.sort(lines)
  -- No match can simply mean the request was claimed since the last reload; the website works that out.
  if #lines == 0 then lines[1] = ("Guild bank items delivered to %s."):format(to) end
  for _, line in ipairs(lines) do ns.Print(line) end
  OfferReload(table.concat(lines, "\n"))
end

local function AddUp(given, key, count)
  if key then given[key] = (given[key] or 0) + ((count and count > 0) and count or 1) end
end

-- Mail
local attached, cod, sending = {}, 0, nil
local lastFull, lastFullAt = {}, -1

--- The item in a mail slot. Some clients don't offer links there, so match a known bank item by name.
local function MailItemKey(i)
  local link = GetSendMailItemLink and GetSendMailItemLink(i)
  if link then return ns.LearnItem(link) end
  local name, itemID = GetSendMailItem(i)
  for key, item in pairs(ns.db.items) do
    if item.name == name and tonumber(key:match("^%d+")) == itemID then return key end
  end
end

local function ReadAttachments()
  local given = {}
  for i = 1, ATTACHMENTS_MAX_SEND or 12 do
    if HasSendMailItem(i) then
      local _, _, _, count = GetSendMailItem(i)
      AddUp(given, MailItemKey(i), count)
    end
  end
  return given
end

ns.On("MAIL_SEND_INFO_UPDATE", function()
  attached = ReadAttachments()
  if next(attached) then lastFull = attached else lastFullAt = GetTime() end
  Deliver.Step()
end)
hooksecurefunc("SetSendMailCOD", function(amount) cod = tonumber(amount) or 0 end)
hooksecurefunc("SendMail", function(to)
  -- The game may have emptied the slots a moment before this runs; then use what was in them.
  local given = next(attached) and attached or (lastFullAt == GetTime() and lastFull) or {}
  sending = { to = to, given = given, cod = cod > 0 and cod or nil }
end)
ns.On("MAIL_SEND_SUCCESS", function()
  local mail = sending
  sending = nil
  if mail then RecordDelivery("mail", strtrim(mail.to or ""), mail.given, mail.cod) end
end)
ns.On("MAIL_FAILED", function() sending = nil end)

-- Trade
local trade

local function ReadTrade()
  local given = {}
  for i = 1, MAX_TRADE do
    local link = GetTradePlayerItemLink(i)
    if link then
      local _, _, count = GetTradePlayerItemInfo(i)
      AddUp(given, ns.LearnItem(link), count)
    end
  end
  return given
end

ns.On("TRADE_SHOW", function()
  trade = { to = ns.FullName("NPC"), given = {}, open = true }
  if ns.UI then ns.UI.AutoShow(trade.to) end
end)
ns.On("TRADE_PLAYER_ITEM_CHANGED", function() Deliver.Step() end)
-- What's on the table when someone accepts is what changes hands: any change after that
-- cancels the accept, and the slots are already empty by the time the trade completes.
ns.On("TRADE_ACCEPT_UPDATE", function()
  if trade and trade.open then trade.given = ReadTrade() end
end)
ns.On("TRADE_CLOSED", function()
  if trade then trade.open = false end -- "Trade complete" can come just after this
  Deliver.Stop()
  if ns.UI then ns.UI.Refresh() end
end)
ns.On("UI_INFO_MESSAGE", function(_, text)
  if text ~= ERR_TRADE_COMPLETE or not trade then return end
  local done = trade
  trade = nil
  RecordDelivery("trade", done.to, done.given)
end)

function Deliver.TradingWith() return trade and trade.open and trade.to or nil end

ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)
  if kind ~= Enum.PlayerInteractionType.MailInfo then return end
  Deliver.mailOpen = true
  if ns.UI then ns.UI.AutoShow() end
end)
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
  if kind ~= Enum.PlayerInteractionType.MailInfo then return end
  Deliver.mailOpen = false
  Deliver.Stop()
  if ns.UI then ns.UI.Refresh() end
end)

-- ---------- Doing the clicking ----------

local job -- { id, kind, tries, last }

function Deliver.Stop() job = nil; if ns.Bank then ns.Bank.pullingFor = nil end end
function Deliver.IsBusy() return job ~= nil end

local function FindRequest(id)
  for _, r in ipairs(ns.Requests()) do if r.id == id then return r end end
end

local function EmptyBagSlot()
  for bag = 0, NUM_BAG_SLOTS or 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      if not C_Container.GetContainerItemInfo(bag, slot) then return bag, slot end
    end
  end
end

local function BagStacks(key)
  local out = {}
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 5 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and not info.isLocked and not info.isBound and Logic.ItemKey(info.hyperlink) == key then
        out[#out + 1] = { n = info.stackCount or 1, bag = bag, slot = slot }
      end
    end
  end
  return out
end

--- One withdrawal. Returns true if it did something, or false and why not.
local function StepBank(r)
  if not ns.Bank.IsReady() then return false, "Wait for the bank scan to finish, then try again." end
  local missing
  for _, i in ipairs(r.items) do
    local need = i.qty - i.pulled
    if need > 0 then
      local stack, n = Logic.PickStack(ns.Bank.Stacks(i.key), need)
      if stack then
        local bag, slot = EmptyBagSlot()
        if not bag then return false, "Your bags are full." end
        if n == stack.n then
          AutoStoreGuildBankItem(stack.tab, stack.slot)
        else
          ClearCursor()
          SplitGuildBankItem(stack.tab, stack.slot, n)
          C_Container.PickupContainerItem(bag, slot)
        end
        return true
      end
      missing = missing or ("Can't find %dx %s in the tabs you can take from."):format(need, i.name)
    end
  end
  return false, missing
end

--- Puts one stack into the mail or trade window, splitting it off first if needed.
local function StepAttach(r, already, slots, isFree, put)
  local missing
  for _, i in ipairs(r.items) do
    local need = i.qty - i.delivered - (already[i.key] or 0)
    if need > 0 then
      local stack, n = Logic.PickStack(BagStacks(i.key), need)
      if stack and n < stack.n then
        local bag, slot = EmptyBagSlot()
        if not bag then return false, "You need one empty bag slot to split a stack." end
        C_Container.SplitContainerItem(stack.bag, stack.slot, n)
        C_Container.PickupContainerItem(bag, slot)
        return true
      elseif stack then
        for s = 1, slots do
          if isFree(s) then
            C_Container.PickupContainerItem(stack.bag, stack.slot)
            put(s)
            return true
          end
        end
        return false, "No room for the rest. Send this one, then press the button again."
      end
      missing = missing or ("%dx %s isn't in your bags."):format(need, i.name)
    end
  end
  return false, missing
end

local STEPS = {
  bank = StepBank,
  mail = function(r)
    if not Deliver.mailOpen then return false end
    return StepAttach(r, ReadAttachments(), ATTACHMENTS_MAX_SEND or 12,
      function(s) return not HasSendMailItem(s) end, function(s) ClickSendMailItemButton(s) end)
  end,
  trade = function(r)
    if not Deliver.TradingWith() then return false end
    return StepAttach(r, ReadTrade(), MAX_TRADE,
      function(s) return not GetTradePlayerItemLink(s) end, function(s) ClickTradeButton(s) end)
  end,
}

local MAX_STEPS = 60
local Next

local function Tick(mine, timedOut)
  if job ~= mine then return end
  local r = FindRequest(mine.id)
  if not r then return Deliver.Stop() end
  if CursorHasItem() then -- still moving, or something is stuck on the cursor
    mine.stuck = (mine.stuck or 0) + 1
    if mine.stuck > 10 then
      ns.Print("Stopped: put down the item on your cursor, then try again.")
      Deliver.Stop()
      return ns.UI.Refresh()
    end
    return Next(mine)
  end
  -- Never take more until the last withdrawal has been counted, or lag would take it twice.
  if mine.takenAt == ns.db.seq then
    if not timedOut then return end
    ns.Print("Stopped: the bank didn't answer. Check your bags, then try again.")
    Deliver.Stop()
    return ns.UI.Refresh()
  end
  mine.stuck, mine.steps = 0, mine.steps + 1
  local more, problem = STEPS[mine.kind](r)
  mine.takenAt = more and mine.kind == "bank" and ns.db.seq or nil
  if more and mine.steps < MAX_STEPS then return Next(mine) end
  Deliver.Stop()
  if problem then ns.Print(problem)
  elseif more then ns.Print("Stopped: this is taking too long. Check your bags and try again.") end
  if ns.UI then ns.UI.Refresh() end
end

--- Waits for the last move to show up before doing the next: straight after the game confirms
--- it, or after a few seconds if it never does.
function Next(mine)
  mine.ticket = (mine.ticket or 0) + 1
  local ticket = mine.ticket
  C_Timer.After(mine.kind == "bank" and 6 or 3, function()
    if job == mine and mine.ticket == ticket then Tick(mine, true) end
  end)
end

local Soon = ns.Debounce(0.3, function() if job then Tick(job) end end)
function Deliver.Step() if job then Soon() end end
ns.On("BAG_UPDATE_DELAYED", function() if job and job.kind ~= "bank" then Soon() end end)

local function Start(kind, id)
  job = { id = id, kind = kind, steps = 0 }
  Deliver.lastId = id
  Tick(job)
  if ns.UI then ns.UI.Refresh() end
end

function Deliver.TakeFromBank(id)
  ns.Bank.pullingFor = id
  Start("bank", id)
  ns.Bank.pullingFor = job and id or nil
end

function Deliver.FillMail(id)
  local r = FindRequest(id)
  if not r then return end
  MailFrameTab_OnClick(nil, 2)
  SendMailNameEditBox:SetText(r.to)
  SendMailSubjectEditBox:SetText(("Guild bank request #%d"):format(id))
  Start("mail", id)
end

function Deliver.FillTrade(id) Start("trade", id) end
