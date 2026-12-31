-- Pure helpers with no game calls, so they can be unit tested outside the game.
local _, ns = ...

local Logic = {}
ns.Logic = Logic

--- A stable name for "this exact item": its link without the parts that depend on who is
--- looking (character level, spec) or on the single copy (unique id, who crafted it).
--- "of the Eagle" and "of the Monkey" versions get different keys.
function Logic.ItemKey(link)
  local body = type(link) == "string" and link:match("item:([^|]+)")
  if not body then return nil end
  local parts = {}
  for part in (body .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = part end
  if not tonumber(parts[1]) then return nil end
  -- 8 unique id, 9 level, 10 spec, 12 where it came from
  for _, i in ipairs({ 8, 9, 10, 12 }) do
    if parts[i] then parts[i] = "" end
  end
  for i = 2, #parts do
    if parts[i] == "0" or not parts[i]:match("^%-?%d+$") then parts[i] = "" end
  end
  while #parts > 1 and parts[#parts] == "" do parts[#parts] = nil end
  return table.concat(parts, ":")
end

function Logic.NameFromLink(link)
  return type(link) == "string" and link:match("|h%[(.-)%]|h") or nil
end

--- "Peyter-Elder", "peyter elder" and "Peyter Elder" are the same character.
function Logic.NormalName(name)
  if type(name) ~= "string" then return "" end
  return (name:lower():gsub("[%s%-]+", " "):gsub("^ ", ""):gsub(" $", ""))
end

--- The requests as they stand right now: what the website last said, plus what this officer
--- did since then that the website hasn't confirmed yet.
function Logic.CurrentRequests(claimed, events, ackSeq)
  local out, byId = {}, {}
  for _, r in ipairs(claimed or {}) do
    local copy = { id = r.id, to = r.to, note = r.note, at = r.at, items = {} }
    for _, i in ipairs(r.items or {}) do
      copy.items[#copy.items + 1] = {
        key = i.key, id = i.id, name = i.name, quality = i.quality,
        qty = i.qty or 0, pulled = i.pulled or 0, delivered = i.delivered or 0,
      }
    end
    out[#out + 1] = copy
    byId[copy.id] = copy
  end
  for _, e in ipairs(events or {}) do
    if e.seq > (ackSeq or 0) then
      for _, a in ipairs(e.alloc or {}) do
        for _, i in ipairs(byId[a.req] and byId[a.req].items or {}) do
          if i.key == e.key then
            if e.type == "withdraw" then
              i.pulled = math.min(i.qty, i.pulled + a.n)
            elseif e.type == "deposit" then
              i.pulled = math.max(i.delivered, i.pulled - a.n)
            else
              i.delivered = math.min(i.qty, i.delivered + a.n)
              i.pulled = math.max(i.pulled, i.delivered)
            end
          end
        end
      end
    end
  end
  return out
end

function Logic.IsDone(request)
  for _, i in ipairs(request.items) do
    if i.delivered < i.qty then return false end
  end
  return true
end

--- How many of an item a request still needs for each kind of step.
local NEED = {
  withdraw = function(i) return i.qty - i.pulled end,
  deliver = function(i) return i.qty - i.delivered end,
  deposit = function(i) return i.pulled - i.delivered end,
}

--- Shares `count` of an item out over the requests that need it, oldest first, or `preferId`
--- first when the officer pressed a button for that request. `to` limits it to one recipient.
--- Returns { { req = id, n = amount }, ... } and the total shared out.
function Logic.Allocate(requests, key, count, step, to, preferId)
  local order = {}
  for _, r in ipairs(requests) do
    if not to or Logic.NormalName(r.to) == Logic.NormalName(to) then order[#order + 1] = r end
  end
  table.sort(order, function(a, b)
    if (a.id == preferId) ~= (b.id == preferId) then return a.id == preferId end
    return a.id < b.id
  end)
  local out, left = {}, count
  for _, r in ipairs(order) do
    for _, i in ipairs(r.items) do
      if i.key == key and left > 0 then
        local n = math.min(left, NEED[step](i))
        if n > 0 then
          out[#out + 1] = { req = r.id, n = n }
          left = left - n
        end
      end
    end
  end
  return out, count - left
end

--- Compares what left the bags with what arrived in the bank, and the other way round.
--- bags and bagsBefore: { [key] = count }; bank and bankBefore: { [tab] = { [key] = count } }.
--- Returns the moves, and updates the "before" tables so each move is reported once. Changes
--- on only one side (someone else at the bank, loot) are left alone.
function Logic.FindMoves(bagsBefore, bags, bankBefore, bank)
  local moves = {}
  for tab, before in pairs(bankBefore) do
    local now = bank[tab] or before
    local keys = {}
    for k in pairs(before) do keys[k] = true end
    for k in pairs(now) do keys[k] = true end
    for k in pairs(keys) do
      local bankGain = (now[k] or 0) - (before[k] or 0)
      local bagGain = (bags[k] or 0) - (bagsBefore[k] or 0)
      if bankGain < 0 and bagGain > 0 then
        local n = math.min(-bankGain, bagGain)
        moves[#moves + 1] = { type = "withdraw", tab = tab, key = k, count = n }
        before[k] = (before[k] or 0) - n
        bagsBefore[k] = (bagsBefore[k] or 0) + n
      elseif bankGain > 0 and bagGain < 0 then
        local n = math.min(bankGain, -bagGain)
        moves[#moves + 1] = { type = "deposit", tab = tab, key = k, count = n }
        before[k] = (before[k] or 0) + n
        bagsBefore[k] = (bagsBefore[k] or 0) - n
      end
    end
  end
  table.sort(moves, function(a, b)
    if a.tab ~= b.tab then return a.tab < b.tab end
    return a.key < b.key
  end)
  return moves
end

--- Which stack to use to hand over exactly `need`: the biggest one that fits whole, or else
--- one to split. stacks: { { n = count, ... }, ... }. Returns the stack and how many to take.
function Logic.PickStack(stacks, need)
  local whole, bigger
  for _, s in ipairs(stacks) do
    if s.n <= need then
      if not whole or s.n > whole.n then whole = s end
    elseif not bigger or s.n < bigger.n then
      bigger = s
    end
  end
  if whole then return whole, whole.n end
  if bigger then return bigger, need end
end
