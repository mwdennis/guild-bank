-- A small stand-in for the parts of the game the addon uses: a guild bank, bags, mail, trades,
-- timers and saved files. It copies the awkward bits too: replies arrive later, tabs are empty
-- until asked for, and moved items are briefly locked. Load with dofile("spec/wow.lua").
local W = {}

-- ---------- JSON and base64, as the client provides them ----------
local json = {}
local function quote(s)
  return '"' .. s:gsub('[%c"\\]', function(c) return ("\\u%04x"):format(c:byte()) end) .. '"'
end
function json.encode(v)
  local t = type(v)
  if t == "string" then return quote(v) end
  if t == "number" then return ("%.14g"):format(v) end
  if t == "boolean" then return tostring(v) end
  if t ~= "table" then return "null" end
  local out = {}
  if #v > 0 then
    for i, x in ipairs(v) do out[i] = json.encode(x) end
    return "[" .. table.concat(out, ",") .. "]"
  end
  for k, x in pairs(v) do out[#out + 1] = quote(tostring(k)) .. ":" .. json.encode(x) end
  return "{" .. table.concat(out, ",") .. "}" -- like the client, an empty list comes out as {}
end
function json.decode(s)
  local p = 1
  local value
  local function ws() p = s:find("%S", p) or #s + 1 end
  local function str()
    local out = {}
    p = p + 1
    while true do
      local c = s:sub(p, p)
      if c == '"' then p = p + 1; return table.concat(out) end
      if c == "\\" then
        local e = s:sub(p + 1, p + 1)
        if e == "u" then
          local n = tonumber(s:sub(p + 2, p + 5), 16)
          out[#out + 1] = n < 128 and string.char(n) or "?"
          p = p + 6
        else
          out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[e] or e
          p = p + 2
        end
      else
        assert(c ~= "", "unterminated string")
        out[#out + 1] = c
        p = p + 1
      end
    end
  end
  function value()
    ws()
    local c = s:sub(p, p)
    if c == "{" or c == "[" then
      local out, close = {}, c == "{" and "}" or "]"
      p = p + 1
      ws()
      if s:sub(p, p) == close then p = p + 1; return out end
      while true do
        ws()
        if c == "{" then
          local k = str()
          ws(); assert(s:sub(p, p) == ":"); p = p + 1
          out[k] = value()
        else
          out[#out + 1] = value()
        end
        ws()
        local d = s:sub(p, p)
        p = p + 1
        if d == close then return out end
        assert(d == ",", "bad json at " .. p)
      end
    elseif c == '"' then return str()
    elseif s:sub(p, p + 3) == "true" then p = p + 4; return true
    elseif s:sub(p, p + 4) == "false" then p = p + 5; return false
    elseif s:sub(p, p + 3) == "null" then p = p + 4; return nil end
    local n = s:match("^%-?[%d%.eE%+%-]+", p)
    p = p + #assert(n, "bad json at " .. p)
    return tonumber(n)
  end
  return value()
end
local B = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(s)
  local out = {}
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    for k = 3, 0, -1 do
      local x = math.floor(n / 64 ^ k) % 64
      out[#out + 1] = (k == 1 and not b or k == 0 and not c) and "=" or B:sub(x + 1, x + 1)
    end
  end
  return table.concat(out)
end
local function unb64(s)
  local out, n, bits = {}, 0, 0
  for c in s:gmatch("[%w%+/]") do
    n = n * 64 + B:find(c, 1, true) - 1
    bits = bits + 6
    if bits >= 8 then
      bits = bits - 8
      out[#out + 1] = string.char(math.floor(n / 2 ^ bits) % 256)
      n = n % 2 ^ bits
    end
  end
  return table.concat(out)
end
W.json, W.b64, W.unb64 = json, b64, unb64

-- ---------- The world ----------
W.items = {
  potion = "|cffffffff|Hitem:118::::::::60:258:::::::|h[Minor Healing Potion]|h|r",
  cloak = "|cff1eff00|Hitem:9790::::::::60:258::1:1:1234:::::|h[Bandit's Cloak of the Eagle]|h|r",
}
local STACK = { potion = 20, cloak = 1 }

function W.New(opts)
  local G = { now = opts.now or 1700000000, clock = 0, printed = {}, lag = opts.lag or 0.05 }
  G.bank = opts.bank          -- { [tab] = { name =, view =, [slot] = { id, n } } }
  G.bags = { [0] = {}, {}, {}, {}, {}, {} }
  G.logs, G.loaded = opts.logs or {}, {}
  G.mail, G.trade, G.cursor = {}, {}, nil
  local E = setmetatable({}, { __index = _G })
  E._G = E
  G.env = E

  local timers = {}
  local function after(sec, fn) timers[#timers + 1] = { at = G.clock + sec, fn = fn, n = #timers } end
  function G.run(sec)
    local stop = G.clock + sec
    while true do
      local best
      for i, t in ipairs(timers) do if t.at <= stop and (not best or t.at < timers[best].at) then best = i end end
      if not best then break end
      local t = table.remove(timers, best)
      G.clock = math.max(G.clock, t.at)
      t.fn()
    end
    G.clock = stop
  end

  -- frames: anything asked of them works, and events reach OnEvent
  local listeners = {}
  local function Frame()
    local f = { shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
      if k == "RegisterEvent" then return function(_, e) listeners[e] = listeners[e] or {}; table.insert(listeners[e], f) end end
      if k == "SetScript" then return function(_, s, fn) f.scripts[s] = fn end end
      if k == "Show" then return function() f.shown = true end end
      if k == "Hide" then return function() f.shown = false end end
      if k == "SetShown" then return function(_, v) f.shown = v end end
      if k == "IsShown" then return function() return f.shown end end
      if k == "SetText" then return function(_, v) f.text = v end end
      if k == "GetText" then return function() return f.text end end
      if k == "GetStringHeight" then return function() return 12 end end
      if k == "CreateFontString" or k == "CreateTexture" then return function() return Frame() end end
      if type(k) == "string" and k:match("^%u") and k ~= "TitleText" then return function() end end
    end })
  end
  G.frames = {}
  function E.CreateFrame(_, name) local f = Frame(); G.frames[#G.frames + 1] = f; if name then E[name] = f end; return f end
  function G.fire(event, ...) for _, f in ipairs(listeners[event] or {}) do f.scripts.OnEvent(f, event, ...) end end
  local function later(event, ...) local a = { ... }; after(G.lag, function() G.fire(event, unpack(a)) end) end

  E.UIParent, E.UISpecialFrames, E.SlashCmdList, E.GameTooltip = Frame(), {}, {}, Frame()
  E.DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) G.printed[#G.printed + 1] = t end }
  E.C_Timer = { After = after }
  E.Enum = { PlayerInteractionType = { GuildBanker = 10, MailInfo = 17 } }
  E.GetServerTime = function() return math.floor(G.now + G.clock) end
  E.GetTime = function() return G.clock end
  E.date, E.tinsert, E.strtrim = os.date, table.insert, function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
  E.UNKNOWN, E.ERR_TRADE_COMPLETE = "Unknown", "Trade complete."
  E.NUM_BAG_SLOTS, E.NUM_TOTAL_EQUIPPED_BAG_SLOTS, E.ATTACHMENTS_MAX_SEND = 4, 5, 12
  E.C_EncodingUtil = { SerializeJSON = json.encode, DeserializeJSON = json.decode, EncodeBase64 = b64, DecodeBase64 = unb64 }
  E.UnitName = function(u) local n = u == "player" and opts.player or G.partner; if n then return n:match("^(%S+) ?(.*)$") end end
  E.GetGuildInfo = function() return opts.guild end
  E.OKAY, E.StaticPopupDialogs, G.reloads = "Okay", {}, 0
  E.ReloadUI = function() G.reloads = G.reloads + 1 end
  E.StaticPopup_Show = function(name, a, b) G.popup = { name = name, text = E.StaticPopupDialogs[name].text:format(a, b) } end
  E.hooksecurefunc = function(name, fn)
    local old = E[name]
    E[name] = function(...) old(...); fn(...) end
  end
  E.C_Item = {
    GetItemInfoInstant = function(l) return 1, l:find("potion", 1, true) and "x" or "Consumable", "Potion" end,
    GetItemInfo = function(l) return l:match("%[(.-)%]"), l, 1, 10, 5 end,
  }

  -- the minimap button libraries
  G.minimap = {}
  local libs = {
    ["LibDataBroker-1.1"] = { NewDataObject = function(_, _, o) G.minimap.launcher = o; return o end },
    ["LibDBIcon-1.0"] = {
      Register = function(_, _, _, saved) G.minimap.shown = not saved.hide end,
      Show = function() G.minimap.shown = true end,
      Hide = function() G.minimap.shown = false end,
    },
  }
  E.LibStub = function(name) return libs[name] end

  -- bags and cursor
  local function sizeOf(bag) return bag == 0 and 16 or (bag == 1 and 4 or 0) end
  local function dropInBags(id, n)
    for bag = 0, 1 do for s = 1, sizeOf(bag) do
      local b = G.bags[bag][s]
      if b and b.id == id and b.n < STACK[id] and n > 0 then local k = math.min(n, STACK[id] - b.n); b.n = b.n + k; n = n - k end
    end end
    for bag = 0, 1 do for s = 1, sizeOf(bag) do
      if not G.bags[bag][s] and n > 0 then local k = math.min(n, STACK[id]); G.bags[bag][s] = { id = id, n = k }; n = n - k end
    end end
    assert(n == 0, "bags full")
  end
  G.give = dropInBags
  function G.count(id) local n = 0; for _, b in pairs(G.bags) do for _, i in pairs(b) do if i.id == id then n = n + i.n end end end; return n end
  local C = {}
  E.C_Container = C
  C.GetContainerNumSlots = sizeOf
  C.GetContainerItemInfo = function(bag, s)
    local i = G.bags[bag][s]
    return i and { hyperlink = W.items[i.id], stackCount = i.n, isLocked = i.locked or false, isBound = false } or nil
  end
  local function bagsChanged() later("BAG_UPDATE_DELAYED") end
  C.SplitContainerItem = function(bag, s, n) G.cursor = { id = G.bags[bag][s].id, n = n, from = G.bags[bag][s], split = true } end
  C.PickupContainerItem = function(bag, s)
    local cur = G.cursor
    if not cur then
      local i = G.bags[bag][s]
      if i and not i.locked then i.locked = true; G.cursor = { id = i.id, n = i.n, from = i, bag = bag, slot = s } end
      return
    end
    assert(not G.bags[bag][s], "slot in use")
    G.cursor = nil
    after(G.lag, function()
      if cur.bankTab then
        local b = G.bank[cur.bankTab][cur.bankSlot]
        b.n = b.n - cur.n
        if b.n <= 0 then G.bank[cur.bankTab][cur.bankSlot] = nil end
        later("GUILDBANKBAGSLOTS_CHANGED")
      else
        cur.from.n = cur.from.n - cur.n
      end
      G.bags[bag][s] = { id = cur.id, n = cur.n }
      bagsChanged()
    end)
  end
  E.CursorHasItem = function() return G.cursor ~= nil end
  E.ClearCursor = function() G.cursor = nil end

  -- guild bank
  E.GetNumGuildBankTabs = function() return #G.bank end
  E.GetGuildBankTabInfo = function(t) local b = G.bank[t]; if b then return b.name, 1, b.view ~= false, true, -1, b.remaining or -1 end end
  E.QueryGuildBankTab = function(t) after(G.lag, function() if not G.silent then G.loaded[t] = true; G.fire("GUILDBANKBAGSLOTS_CHANGED") end end) end
  E.QueryGuildBankLog = function() after(G.lag, function() if not G.silent then G.fire("GUILDBANKLOG_UPDATE") end end) end
  E.GetGuildBankItemInfo = function(t, s) local i = G.loaded[t] and G.bank[t][s]; if i then return 134, i.n, i.locked or false, false, 1 end end
  E.GetGuildBankItemLink = function(t, s) local i = G.loaded[t] and G.bank[t][s]; return i and W.items[i.id] end
  E.GetNumGuildBankTransactions = function(t) return #(G.logs[t] or {}) end
  E.GetGuildBankTransaction = function(t, i) local e = G.logs[t][i]; return e[1], e[2], W.items[e[3]], e[4], e.from, e.to, 0, 0, e.days or 0, e[5] or 0 end
  E.AutoStoreGuildBankItem = function(t, s)
    local i = G.bank[t][s]
    if i.locked then return end
    i.locked = true
    if G.silent then return end
    after(G.lag, function() G.bank[t][s] = nil; G.fire("GUILDBANKBAGSLOTS_CHANGED") end)
    after(G.lag * 3, function() dropInBags(i.id, i.n); G.fire("BAG_UPDATE_DELAYED") end)
  end
  E.SplitGuildBankItem = function(t, s, n) G.cursor = { id = G.bank[t][s].id, n = n, bankTab = t, bankSlot = s } end
  function G.deposit(bag, s, t, slot)
    local i = G.bags[bag][s]
    G.bags[bag][s] = nil
    G.bank[t][slot] = { id = i.id, n = i.n }
    later("GUILDBANKBAGSLOTS_CHANGED"); bagsChanged()
  end

  -- mail
  E.HasSendMailItem = function(i) return G.mail[i] ~= nil end
  E.GetSendMailItem = function(i) local m = G.mail[i]; if m then return W.items[m.id]:match("%[(.-)%]"), tonumber(W.items[m.id]:match("item:(%d+)")), 1, m.n, 1 end end
  E.GetSendMailItemLink = opts.noMailLinks and nil or function(i) return G.mail[i] and W.items[G.mail[i].id] end
  E.ClickSendMailItemButton = function(i) G.mail[i] = G.cursor; G.cursor = nil; later("MAIL_SEND_INFO_UPDATE") end
  E.SetSendMailCOD, E.MailFrameTab_OnClick = function() end, function() end
  E.SendMailNameEditBox, E.SendMailSubjectEditBox = Frame(), Frame()
  E.SendMail = function()
    after(G.lag, function()
      if G.mailFails then G.mailFails = nil; return G.fire("MAIL_FAILED") end
      for _, m in pairs(G.mail) do G.bags[m.bag][m.slot] = nil end
      G.mail = {}
      G.fire("MAIL_SEND_INFO_UPDATE"); G.fire("MAIL_SEND_SUCCESS")
    end)
  end
  -- trade
  E.GetTradePlayerItemLink = function(i) return G.trade[i] and W.items[G.trade[i].id] end
  E.GetTradePlayerItemInfo = function(i) local m = G.trade[i]; if m then return "x", 1, m.n end end
  E.ClickTradeButton = function(i) G.trade[i] = G.cursor; G.cursor = nil; later("TRADE_PLAYER_ITEM_CHANGED", i) end
  function G.startTrade(with) G.partner = with; G.fire("TRADE_SHOW") end
  function G.finishTrade(ok)
    if ok then G.fire("TRADE_ACCEPT_UPDATE", 1, 1); for _, m in pairs(G.trade) do G.bags[m.bag][m.slot] = nil end
    else for _, m in pairs(G.trade) do m.from.locked = nil end end
    G.trade = {}
    G.fire("TRADE_CLOSED")
    if ok then G.fire("UI_INFO_MESSAGE", 1, "Trade complete.") end
  end

  -- loading and saving, as the client does it
  function G.load(dir, saved, inbox)
    E.GuildBankSyncDB = saved
    local ns = {}
    for line in io.lines(dir .. "/GuildBankSync.toc") do
      local file = line:match("^(%w+%.lua)")
      if file then
        local chunk = assert(loadfile((file == "Inbox.lua" and inbox) or (dir .. "/" .. file)))
        setfenv(chunk, E)("GuildBankSync", ns)
      end
    end
    G.fire("ADDON_LOADED", "GuildBankSync"); G.fire("PLAYER_LOGIN")
    return ns
  end
  function G.save(file)
    G.fire("PLAYER_LOGOUT")
    if file then
      local function ser(v, pad)
        if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
        local out = { "{\r\n" }
        for k, x in pairs(v) do out[#out + 1] = pad .. "[" .. (type(k) == "string" and ("%q"):format(k) or k) .. "] = " .. ser(x, pad) .. ",\r\n" end
        return table.concat(out) .. "}"
      end
      local f = assert(io.open(file, "wb"))
      f:write("\r\nGuildBankSyncDB = " .. ser(E.GuildBankSyncDB, "") .. "\r\n")
      f:close()
    end
    return E.GuildBankSyncDB
  end
  function G.openBank() G.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 10) end
  function G.closeBank() G.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 10) end
  function G.openMail() G.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17) end
  return G
end

return W
