-- Saved data, the event queue sent to the website, and small shared helpers.
local ADDON, ns = ...
local Logic = ns.Logic

local db
local frame = CreateFrame("Frame")
local handlers = {}

--- Calls fn(...) whenever a game event fires. Several files can listen to the same event.
function ns.On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    frame:RegisterEvent(event)
  end
  table.insert(handlers[event], fn)
end
frame:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event] or {}) do fn(...) end
end)

function ns.Print(text)
  DEFAULT_CHAT_FRAME:AddMessage("|cffe3b04bGuild Bank Sync:|r " .. text)
end

--- Runs fn once, `delay` seconds after the last call.
function ns.Debounce(delay, fn)
  local ticket = 0
  return function()
    ticket = ticket + 1
    local mine = ticket
    C_Timer.After(delay, function() if mine == ticket then fn() end end)
  end
end

local function FullName(unit)
  local name, surname = UnitName(unit)
  if not name or (issecretvalue and issecretvalue(name)) then return nil end
  if surname and surname ~= "" then return name .. " " .. surname end
  return name
end
ns.FullName = FullName

-- ---------- What the website sent ----------

ns.inbox = {}

local function ReadInbox()
  if type(ns.inboxData) ~= "string" or ns.inboxData == "" then return end
  local ok, data = pcall(function()
    return C_EncodingUtil.DeserializeJSON(C_EncodingUtil.DecodeBase64(ns.inboxData))
  end)
  if ok and type(data) == "table" and data.v == 1 then ns.inbox = data end
end

--- Is this character in the guild the website belongs to? (Before the first sync: any guild.)
function ns.InOurGuild()
  local guild = GetGuildInfo("player")
  if not guild then return false end
  return not ns.inbox.guild or Logic.NormalName(ns.inbox.guild) == Logic.NormalName(guild)
end

-- ---------- Saved data ----------

local function NewInstallId()
  local out = {}
  for i = 1, 20 do out[i] = ("%x"):format(math.random(0, 15)) end
  return ("%x-%s"):format(GetServerTime(), table.concat(out))
end

local function AckSeq()
  for _, a in ipairs(ns.inbox.acks or {}) do
    if a.install == db.install then return a.seq end
  end
  return 0
end

function ns.Requests()
  local out = {}
  for _, r in ipairs(Logic.CurrentRequests(ns.inbox.claimed, db.events, AckSeq())) do
    if not Logic.IsDone(r) then out[#out + 1] = r end
  end
  return out
end

function ns.UnsentCount() return #db.events end

--- Remembers an item's details, so the website can show it.
function ns.LearnItem(link, quality)
  local key = Logic.ItemKey(link)
  if not key then return nil end
  local item = db.items[key] or {}
  db.items[key] = item
  item.name = Logic.NameFromLink(link) or item.name
  item.quality = quality or item.quality
  if not item.type then
    local _, kind, subkind = C_Item.GetItemInfoInstant(link)
    item.type, item.subtype = kind, subkind
  end
  if not item.level then
    local name, _, itemQuality, _, minLevel = C_Item.GetItemInfo(link)
    if name then item.level, item.quality = minLevel or 0, item.quality or itemQuality end
  end
  return key
end

function ns.ItemName(key) return db.items[key] and db.items[key].name or "item" end

--- Items this character took out of the bank and still has: { [key] = { n = count, tab = tab } }.
function ns.Held()
  local me = FullName("player") or "?"
  db.held[me] = db.held[me] or {}
  return db.held[me]
end

--- Adds something the officer did to the list for the website.
function ns.Record(event)
  db.seq = db.seq + 1
  event.seq = db.seq
  event.at = GetServerTime()
  event.char = FullName("player")
  event.guild = GetGuildInfo("player")
  table.insert(db.events, event)
  if ns.UI then ns.UI.Refresh() end
end

function ns.SaveTab(i, name, slots)
  db.tabs[i] = { i = i, name = name, slots = slots, at = GetServerTime(), char = FullName("player"), guild = GetGuildInfo("player") }
end

function ns.SaveLog(i, entries)
  db.logs[i] = { i = i, entries = entries, at = GetServerTime(), guild = GetGuildInfo("player") }
end

local function Values(t)
  local out = {}
  for _, v in pairs(t) do out[#out + 1] = v end
  return out
end

--- Packs everything into one string that the PC app can pick out of the saved file.
function ns.BuildPayload()
  local used = {}
  for _, t in pairs(db.tabs) do for _, s in ipairs(t.slots) do used[s.key] = true end end
  for _, l in pairs(db.logs) do for _, e in ipairs(l.entries) do used[e.key] = true end end
  for _, e in ipairs(db.events) do used[e.key] = true end
  for _, held in pairs(db.held) do for key in pairs(held) do used[key] = true end end
  local items = {}
  for key, i in pairs(db.items) do
    if used[key] then
      items[#items + 1] = { key = key, name = i.name, quality = i.quality, type = i.type, subtype = i.subtype, level = i.level }
    else
      db.items[key] = nil -- long gone from the bank
    end
  end
  return C_EncodingUtil.EncodeBase64(C_EncodingUtil.SerializeJSON({
    v = 1, install = db.install, items = items, tabs = Values(db.tabs), logs = Values(db.logs), events = db.events,
  }))
end

ns.On("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  GuildBankSyncDB = type(GuildBankSyncDB) == "table" and GuildBankSyncDB or {}
  db = GuildBankSyncDB
  db.payload = nil
  db.install = db.install or NewInstallId()
  db.seq = db.seq or 0
  for _, k in ipairs({ "events", "tabs", "logs", "items", "held" }) do db[k] = db[k] or {} end
  ns.db = db

  ReadInbox()
  local ack, waiting = AckSeq(), {}
  for _, e in ipairs(db.events) do if e.seq > ack then waiting[#waiting + 1] = e end end
  db.events = waiting
  db.seq = math.max(db.seq, ack)
end)

-- Fires on logout and on /reload, just before the game writes the saved file.
ns.On("PLAYER_LOGOUT", function()
  local ok, payload = pcall(ns.BuildPayload)
  db.payload = ok and payload or nil
  db.payloadError = not ok and tostring(payload) or nil
end)
