-- At the guild bank: saves every tab and its log, and notices what you take out or put in.
local _, ns = ...
local Logic = ns.Logic

local Bank = { open = false }
ns.Bank = Bank

local MAX_SLOTS = 98
local STALE = 8 -- seconds before a one-sided change is treated as someone else's

local ready = {}        -- tabs read since the bank was opened
local bagsBefore, bankBefore = {}, {}
local changedAt         -- when a change was first seen on one side only
local waitingFor        -- { event = "...", fn = function(gotEvent) end }

-- ---------- Reading ----------

function Bank.BagCounts()
  local counts = {}
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 5 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local key = info and Logic.ItemKey(info.hyperlink)
      if key then counts[key] = (counts[key] or 0) + (info.stackCount or 1) end
    end
  end
  return counts
end

local function ReadTab(tab)
  local slots, counts = {}, {}
  for slot = 1, MAX_SLOTS do
    local texture, count, _, _, quality = GetGuildBankItemInfo(tab, slot)
    if texture then
      local key = ns.LearnItem(GetGuildBankItemLink(tab, slot), quality)
      if key then
        local n = (count and count > 0) and count or 1
        slots[#slots + 1] = { s = slot, key = key, n = n }
        counts[key] = (counts[key] or 0) + n
      end
    end
  end
  return slots, counts
end

local function SaveTab(tab)
  local slots, counts = ReadTab(tab)
  ns.SaveTab(tab, (GetGuildBankTabInfo(tab)) or ("Tab " .. tab), slots)
  return counts, #slots
end

local function SaveLog(tab)
  local entries = {}
  for i = 1, GetNumGuildBankTransactions(tab) or 0 do
    local kind, name, link, count, tab1, tab2, year, month, day, hour = GetGuildBankTransaction(tab, i)
    local key = link and ns.LearnItem(link)
    if key and kind then
      entries[#entries + 1] = {
        type = kind, name = name or UNKNOWN or "Unknown", key = key, count = (count and count > 0) and count or 1,
        from = kind == "move" and tab1 or nil, to = kind == "move" and tab2 or nil,
        age = (hour or 0) + 24 * ((day or 0) + 30 * ((month or 0) + 12 * (year or 0))),
      }
    end
  end
  ns.SaveLog(tab, entries)
end

-- ---------- Scanning every tab, one request to the server at a time ----------

local function WaitFor(event, seconds, fn)
  local mine = { event = event, fn = fn }
  waitingFor = mine
  C_Timer.After(seconds, function()
    if waitingFor == mine then waitingFor = nil; fn(false) end
  end)
end

local function Answered(event)
  local w = waitingFor
  if w and w.event == event then
    waitingFor = nil
    C_Timer.After(0.2, function() w.fn(true) end) -- let the rest of the tab arrive
  end
end

local session = 0
local function Scan()
  session = session + 1
  local mine, steps, failed = session, {}, 0
  for tab = 1, GetNumGuildBankTabs() or 0 do
    local _, _, viewable = GetGuildBankTabInfo(tab)
    if viewable then
      steps[#steps + 1] = { tab = tab }
      steps[#steps + 1] = { tab = tab, log = true }
    end
  end
  Bank.scanning = #steps > 0

  local function Run(n, try)
    if mine ~= session or not Bank.open then return end
    local step = steps[n]
    if not step then
      Bank.scanning = false
      if #steps > 0 then
        ns.Print(failed == 0 and "Bank saved. It's sent to the website after your next /reload or logout."
          or ("The game didn't answer for %d of %d reads. Close the bank and open it again."):format(failed, #steps))
      end
      if ns.UI then ns.UI.Refresh() end
      return
    end
    WaitFor(step.log and "GUILDBANKLOG_UPDATE" or "GUILDBANKBAGSLOTS_CHANGED", 3, function(answered)
      if mine ~= session or not Bank.open then return end
      if not answered then
        if try < 2 then return Run(n, try + 1) end
        failed = failed + 1 -- keep what we had; never save a tab we couldn't read
      elseif step.log then
        SaveLog(step.tab)
      else
        local slots = ReadTab(step.tab)
        -- An empty tab can just mean "not loaded yet", so ask twice before believing it.
        if #slots == 0 and try < 2 then return Run(n, try + 1) end
        bankBefore[step.tab] = SaveTab(step.tab)
        ready[step.tab] = true
      end
      Run(n + 1, 1)
    end)
    if step.log then QueryGuildBankLog(step.tab) else QueryGuildBankTab(step.tab) end
  end
  Run(1, 1)
end

-- ---------- Noticing withdrawals and deposits ----------

local function Record(move)
  local held = ns.Held()
  local mine = held[move.key] or { n = 0, tab = move.tab }
  local requests = ns.Requests()
  local alloc, shared
  if move.type == "withdraw" then
    alloc, shared = Logic.Allocate(requests, move.key, move.count, "withdraw", nil, Bank.pullingFor)
    mine.n, mine.tab = mine.n + move.count, move.tab
  else
    -- Spare items go back first; only then items that were for a request.
    local forRequests = 0
    for _, r in ipairs(requests) do
      for _, i in ipairs(r.items) do if i.key == move.key then forRequests = forRequests + i.pulled - i.delivered end end
    end
    local spare = math.max(0, mine.n - forRequests)
    if move.count > spare then alloc = Logic.Allocate(requests, move.key, move.count - spare, "deposit") end
    mine.n = math.max(0, mine.n - move.count)
  end
  held[move.key] = mine.n > 0 and mine or nil
  ns.Record({ type = move.type, tab = move.tab, key = move.key, count = move.count, alloc = alloc })
  if shared and shared > 0 then
    ns.Print(("Took %dx %s out for request #%d."):format(shared, ns.ItemName(move.key), alloc[1].req))
  end
end

local Settle, SettleLater
function Settle()
  if not Bank.open then return end
  local bags, bank = Bank.BagCounts(), {}
  for tab in pairs(ready) do bank[tab] = SaveTab(tab) end
  for _, move in ipairs(Logic.FindMoves(bagsBefore, bags, bankBefore, bank)) do
    changedAt = nil
    Record(move)
  end
  -- Anything left over happened on one side only. Give the other side time to catch up
  -- (or the item time to leave the cursor), then accept it as somebody else's change.
  local same = true
  for tab, now in pairs(bank) do
    for k in pairs(now) do same = same and now[k] == (bankBefore[tab][k] or 0) end
    for k, n in pairs(bankBefore[tab]) do same = same and n == (now[k] or 0) end
  end
  for k, n in pairs(bags) do same = same and n == (bagsBefore[k] or 0) end
  for k, n in pairs(bagsBefore) do same = same and n == (bags[k] or 0) end
  changedAt = not same and (changedAt or GetTime()) or nil
  if changedAt and GetTime() - changedAt >= STALE and not CursorHasItem() then
    bagsBefore, changedAt = bags, nil
    for tab, now in pairs(bank) do bankBefore[tab] = now end
  elseif changedAt then
    C_Timer.After(1, SettleLater)
  end
  if ns.Deliver then ns.Deliver.Step() end
end
SettleLater = ns.Debounce(0.4, function() Settle() end)

ns.On("GUILDBANKBAGSLOTS_CHANGED", function()
  if not Bank.open then return end
  Answered("GUILDBANKBAGSLOTS_CHANGED")
  SettleLater()
end)
ns.On("GUILDBANKLOG_UPDATE", function() if Bank.open then Answered("GUILDBANKLOG_UPDATE") end end)
ns.On("BAG_UPDATE_DELAYED", function() if Bank.open then SettleLater() end end)

ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)
  if kind ~= Enum.PlayerInteractionType.GuildBanker then return end
  if not ns.InOurGuild() then return end
  Bank.open, ready, bankBefore, changedAt = true, {}, {}, nil
  bagsBefore = Bank.BagCounts()
  Scan()
  if ns.UI then ns.UI.AutoShow() end
end)

ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
  if kind ~= Enum.PlayerInteractionType.GuildBanker or not Bank.open then return end
  Settle() -- catch a withdrawal made just before closing
  Bank.open, Bank.scanning, waitingFor = false, false, nil
  session = session + 1
  if ns.Deliver then ns.Deliver.Stop() end
  if ns.UI then ns.UI.Refresh() end
end)

-- ---------- Used by the "Take from bank" button ----------

function Bank.IsReady() return Bank.open and not Bank.scanning end

--- Stacks of an item in the bank, in tabs this character may take from.
function Bank.Stacks(key)
  local out = {}
  for tab in pairs(ready) do
    local _, _, _, _, _, remaining = GetGuildBankTabInfo(tab)
    if remaining ~= 0 then -- -1 means no daily limit
      for slot = 1, MAX_SLOTS do
        local _, count, locked = GetGuildBankItemInfo(tab, slot)
        if count and count > 0 and not locked and Logic.ItemKey(GetGuildBankItemLink(tab, slot)) == key then
          out[#out + 1] = { n = count, tab = tab, slot = slot }
        end
      end
    end
  end
  return out
end
