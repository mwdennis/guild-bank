-- Run from the repo root with: lua5.1 spec/addon_spec.lua
local W = dofile("spec/wow.lua")
local ADDON = "GuildBankSync"
local POTION, CLOAK = "118", "9790::::::::::::1:1234"
local passed, failed = 0, 0

local function show(v) return type(v) == "table" and W.json.encode(v) or tostring(v) end
local function eq(want, got, what) if want ~= got then error(("%s: wanted %s, got %s"):format(what or "value", show(want), show(got)), 2) end end
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1 end
  print((ok and "ok    " or "FAIL  ") .. name .. (ok and "" or "\n      " .. tostring(err)))
end

local function bank()
  return {
    { name = "Raid", [1] = { id = "potion", n = 20 }, [2] = { id = "potion", n = 5 }, [7] = { id = "cloak", n = 1 } },
    { name = "Mats", [3] = { id = "potion", n = 20 } },
    { name = "Secret", view = false, [1] = { id = "cloak", n = 1 } },
  }
end
local function claimed(items, to)
  return { v = 1, guild = "Men with Fancy Hats", at = 1700000000, acks = {}, open = {}, claimed = { { id = 12, to = to or "Meg Ember", note = "thanks!", items = items } } }
end
local potions = function(n) return { key = POTION, name = "Minor Healing Potion", quality = 1, qty = n, pulled = 0, delivered = 0 } end

local function start(inbox, over)
  local opts = { player = "Otto Ficer", guild = "Men with Fancy Hats", bank = bank() }
  for k, v in pairs(over or {}) do opts[k] = v end
  local G = W.New(opts)
  local file
  if inbox then
    file = os.tmpname()
    local f = io.open(file, "w")
    f:write('local _, ns = ...\nns.inboxData = "' .. W.b64(W.json.encode(inbox)) .. '"\n')
    f:close()
  end
  local ns = G.load(ADDON, over and over.saved, file)
  if file then os.remove(file) end
  return G, ns, ns.db
end
local function events(db, kind) local out = {}; for _, e in ipairs(db.events) do if not kind or e.type == kind then out[#out + 1] = e end end; return out end

test("item keys ignore who is looking, but keep the suffix", function()
  local _, ns = start()
  eq(POTION, ns.Logic.ItemKey(W.items.potion))
  eq(CLOAK, ns.Logic.ItemKey(W.items.cloak))
  eq(ns.Logic.ItemKey(W.items.cloak), ns.Logic.ItemKey((W.items.cloak:gsub(":60:258", "::1", 1):gsub("9790::::::::", "9790:0:0:0:0:0:0:77:"))))
  eq(nil, ns.Logic.ItemKey("nonsense"))
end)

test("opening the bank saves every visible tab and its log", function()
  local G, _, db = start(nil, { logs = { { { "withdraw", "Meg Ember", "potion", 5, 3, days = 1 } } } })
  G.openBank(); G.run(5)
  eq(3, #db.tabs[1].slots); eq(1, #db.tabs[2].slots); eq(nil, db.tabs[3])
  eq(27, db.logs[1].entries[1].age)
  local data = W.json.decode(W.unb64(G.save().payload))
  eq(2, #data.items); eq("Men with Fancy Hats", data.tabs[1].guild)
end)

test("a bank that doesn't answer never overwrites a good scan with an empty one", function()
  local G, _, db = start()
  G.openBank(); G.run(5); G.closeBank()
  G.silent, G.loaded = true, {}
  G.openBank(); G.run(40)
  eq(3, #db.tabs[1].slots)
end)

test("other guilds' banks are left alone", function()
  local G, _, db = start(claimed({}), { guild = "Rivals" })
  G.openBank(); G.run(5)
  eq(nil, db.tabs[1])
end)

test("take from bank takes exactly what's needed, one step at a time", function()
  for _, lag in ipairs({ 0.05, 0.9 }) do
    local G, ns, db = start(claimed({ potions(28), { key = CLOAK, name = "Cloak", quality = 2, qty = 1 } }), { lag = lag })
    G.openBank(); G.run(20)
    ns.Deliver.TakeFromBank(12); G.run(60)
    eq(28, G.count("potion"), "potions at lag " .. lag); eq(1, G.count("cloak"))
    local n = 0
    for _, e in ipairs(events(db, "withdraw")) do n = n + e.count; eq(12, e.alloc[1].req) end
    eq(29, n, "recorded")
    eq(28, ns.Requests()[1].items[1].pulled)
    eq(false, ns.Deliver.IsBusy())
  end
end)

test("take from bank stops, without taking twice, when the bank stops answering", function()
  local G, ns, db = start(claimed({ potions(25) }))
  G.openBank(); G.run(5)
  G.silent = true
  ns.Deliver.TakeFromBank(12); G.run(60)
  eq(0, #events(db)); eq(false, ns.Deliver.IsBusy())
end)

test("withdrawals by hand and by other people are told apart", function()
  local G, _, db = start(claimed({ potions(10) }))
  G.openBank(); G.run(5)
  G.bank[1][2] = nil; G.fire("GUILDBANKBAGSLOTS_CHANGED"); G.run(20) -- someone else takes 5
  eq(0, #events(db))
  G.give("potion", 5); G.fire("BAG_UPDATE_DELAYED"); G.run(20)       -- we loot 5
  eq(0, #events(db))
  G.env.AutoStoreGuildBankItem(1, 1); G.run(5)                       -- we take 20 by hand
  local e = events(db)
  eq(1, #e); eq(20, e[1].count); eq(10, e[1].alloc[1].n)
end)

test("a withdrawal right before closing the bank is still caught", function()
  local G, _, db = start()
  G.openBank(); G.run(5)
  G.env.AutoStoreGuildBankItem(1, 2); G.run(0.2); G.closeBank()
  eq(1, #events(db, "withdraw"))
end)

test("putting items back: spares first, then what was for a request", function()
  local G, ns, db = start(claimed({ potions(5) }))
  G.openBank(); G.run(5)
  G.env.AutoStoreGuildBankItem(1, 1); G.run(5) -- 20: 5 for the request, 15 spare
  eq(5, ns.Requests()[1].items[1].pulled)
  G.deposit(0, 1, 1, 1); G.run(5)              -- all 20 back
  eq(0, ns.Requests()[1].items[1].pulled)
  eq(5, events(db, "deposit")[1].alloc[1].n)
  eq(nil, ns.Held()[POTION])
end)

test("fill mail splits, addresses and attaches; sending records the delivery", function()
  for _, noLinks in ipairs({ false, true }) do
    local G, ns, db = start(claimed({ potions(13) }), { noMailLinks = noLinks })
    G.openBank(); G.run(5)
    G.env.AutoStoreGuildBankItem(1, 1); G.run(5); G.closeBank()
    G.openMail()
    ns.Deliver.FillMail(12); G.run(20)
    eq("Meg Ember", G.env.SendMailNameEditBox.text)
    eq(13, G.mail[1].n)
    G.mailFails = true
    G.env.SendMail("Meg Ember", "s", ""); G.run(1)
    eq(0, #events(db, "mail"), "failed mail")
    G.env.SendMail("Meg Ember", "s", ""); G.run(1)
    local e = events(db, "mail")
    eq(1, #e); eq(13, e[1].count); eq(13, e[1].alloc[1].n); eq(0, #ns.Requests())
  end
end)

test("trades: recorded only when completed, and only to the right person", function()
  local G, ns, db = start(claimed({ potions(5) }))
  G.openBank(); G.run(5); ns.Deliver.TakeFromBank(12); G.run(10); G.closeBank()
  G.startTrade("Meg Ember"); ns.Deliver.FillTrade(12); G.run(5)
  G.finishTrade(false); G.run(1)
  eq(0, #events(db, "trade"), "cancelled trade")
  G.startTrade("Meg Ember"); ns.Deliver.FillTrade(12); G.run(5)
  G.finishTrade(true); G.run(1)
  eq(5, events(db, "trade")[1].alloc[1].n); eq(0, #ns.Requests())

  G, ns, db = start(claimed({ potions(5) }))
  G.openBank(); G.run(5); ns.Deliver.TakeFromBank(12); G.run(10); G.closeBank()
  G.startTrade("Some Thief"); ns.Deliver.FillTrade(12); G.run(5); G.finishTrade(true); G.run(1)
  eq("Some Thief", events(db, "trade")[1].to); eq(0, #events(db, "trade")[1].alloc); eq(1, #ns.Requests())
end)

test("a delivery offers a reload, and only OK does it", function()
  local second = { id = 13, to = "Bram Oak", items = { potions(5) } }
  local inbox = claimed({ potions(5) })
  table.insert(inbox.claimed, second)
  local G, ns = start(inbox)
  local popup = G.env.StaticPopupDialogs.GUILDBANKSYNC_RELOAD
  G.openBank(); G.run(5); ns.Deliver.TakeFromBank(12); G.run(10); ns.Deliver.TakeFromBank(13); G.run(10); G.closeBank()
  eq(nil, G.popup, "popup before delivering")
  G.startTrade("Meg Ember"); ns.Deliver.FillTrade(12); G.run(5); G.finishTrade(false); G.run(1)
  eq(nil, G.popup, "popup after a cancelled trade")
  G.startTrade("Meg Ember"); ns.Deliver.FillTrade(12); G.run(5); G.finishTrade(true); G.run(1)
  eq(true, G.popup.text:find("Request #12 delivered to Meg Ember", 1, true) ~= nil)
  eq(true, G.popup.text:find("for 1 request.", 1, true) ~= nil, "mentions the other request")
  G.openMail(); ns.Deliver.FillMail(13); G.run(10); G.env.SendMail("Bram Oak", "", ""); G.run(1)
  eq(true, G.popup.text:find("Request #13", 1, true) ~= nil); eq(nil, G.popup.text:find("still have", 1, true))
  eq(0, G.reloads); eq(nil, popup.OnCancel)
  popup.OnAccept(); eq(1, G.reloads)
end)

test("bank items delivered for a request the addon hasn't loaded yet still offer a reload", function()
  local G, _, db = start(claimed({}))
  G.openBank(); G.run(5); G.env.AutoStoreGuildBankItem(1, 7); G.run(5); G.closeBank()
  G.startTrade("Lucy Phurr"); G.env.C_Container.PickupContainerItem(0, 1); G.env.ClickTradeButton(1); G.run(1); G.finishTrade(true); G.run(1)
  eq(1, #events(db, "trade")); eq("GUILDBANKSYNC_RELOAD", G.popup.name)
end)

test("your own mail and trades are never recorded", function()
  local G, _, db = start(claimed({}))
  G.give("cloak", 1)
  G.startTrade("Friend"); G.env.C_Container.PickupContainerItem(0, 1); G.env.ClickTradeButton(1); G.run(1); G.finishTrade(true); G.run(1)
  eq(0, #events(db)); eq(nil, G.popup)
end)

test("after a reload, confirmed events are dropped and progress carries on", function()
  local G, ns = start(claimed({ potions(10) }))
  G.openBank(); G.run(5); ns.Deliver.TakeFromBank(12); G.run(10)
  local saved = G.save()
  local seq = saved.seq
  local _, ns2, db2 = start(claimed({ potions(10) }), { saved = saved }) -- website hasn't answered yet
  eq(10, ns2.Requests()[1].items[1].pulled); eq(#saved.events, #db2.events)
  local item = potions(10); item.pulled = 10
  local inbox = claimed({ item })
  inbox.acks = { { install = saved.install, seq = seq } }
  local _, ns3, db3 = start(inbox, { saved = saved })
  eq(0, #db3.events); eq(10, ns3.Requests()[1].items[1].pulled); eq(seq, db3.seq)
end)

test("a damaged inbox is ignored", function()
  local G = W.New({ player = "Otto Ficer", guild = "x", bank = bank() })
  local file = os.tmpname()
  local f = io.open(file, "w"); f:write('local _, ns = ...\nns.inboxData = "bm9wZQ=="\n'); f:close()
  local ns = G.load(ADDON, nil, file)
  os.remove(file)
  eq(0, #ns.Requests()); ns.UI.Show()
end)

test("the window opens by itself at the bank, a mailbox and a trade with the right member", function()
  local places = {
    bank = function(G) G.openBank() end,
    mail = function(G) G.openMail() end,
    trade = function(G) G.startTrade("Meg Ember") end,
  }
  local function shown(G) local w = rawget(G.env, "GuildBankSyncWindow"); return w ~= nil and w:IsShown() end
  for name, go in pairs(places) do
    local G = start(claimed({ potions(5) }))
    eq(false, shown(G), name .. " before"); go(G); eq(true, shown(G), name)
    G = start(claimed({}))
    go(G); eq(false, shown(G), name .. " with nothing claimed")
  end
  local G = start(claimed({ potions(5) }))
  G.startTrade("Some One"); eq(false, shown(G), "trade with someone else")
end)

test("the minimap button opens the window, sums things up, and can be hidden for good", function()
  local G, ns, db = start(claimed({ potions(5) }))
  local launcher, lines = G.minimap.launcher, {}
  local tip = { AddLine = function(_, t) lines[#lines + 1] = t end, AddDoubleLine = function(_, a, b) lines[#lines + 1] = a .. "=" .. b end }
  launcher.OnTooltipShow(tip)
  eq(true, table.concat(lines, "|"):find("Claimed by you=1|Waiting for an officer=0|Not sent to the website yet=0", 1, true) ~= nil)
  launcher.OnClick(); eq(true, G.env.GuildBankSyncWindow:IsShown())
  launcher.OnClick(); eq(false, G.env.GuildBankSyncWindow:IsShown())
  local slash = G.env.SlashCmdList.GUILDBANKSYNC
  eq(true, G.minimap.shown); slash(" Minimap "); eq(false, G.minimap.shown)
  local G2 = start(nil, { saved = G.save() }); eq(false, G2.minimap.shown, "still hidden after a reload")
  slash("minimap"); eq(true, G.minimap.shown); eq(nil, db.minimap.hide)
  slash("what"); eq(false, G.env.GuildBankSyncWindow:IsShown())
  G2.minimap.launcher.OnTooltipShow(tip) -- not connected yet
  eq(0, #ns.db.events)
end)

test("the window draws in every situation", function()
  local G, ns = start(claimed({ potions(5) }))
  ns.UI.Show(); G.openBank(); ns.UI.Refresh(); G.run(5); ns.UI.Refresh(); G.closeBank(); G.openMail(); G.startTrade("Meg Ember"); G.run(1)
  G.env.SlashCmdList.GUILDBANKSYNC("")
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
