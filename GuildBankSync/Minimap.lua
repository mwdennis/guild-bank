-- The minimap button: click for the request window, hover for a summary, drag to move it.
local _, ns = ...

local Minimap = {}
ns.Minimap = Minimap

local NAME = "GuildBankSync"
local icon

local function Tooltip(tip)
  local toDeliver, open, unsent = #ns.Requests(), #(ns.inbox.open or {}), ns.UnsentCount()
  tip:AddLine("Guild Bank Sync")
  if ns.inbox.guild then
    tip:AddDoubleLine("Claimed by you", toDeliver, 1, 1, 1, 1, 1, 1)
    tip:AddDoubleLine("Waiting for an officer", open, 1, 1, 1, 1, 1, 1)
    tip:AddDoubleLine("Not sent to the website yet", unsent, 1, 1, 1, 1, 1, 1)
    tip:AddLine(("Requests as of %s."):format(date("%H:%M", ns.inbox.at)), 0.6, 0.6, 0.6)
  else
    tip:AddLine("Not connected yet. Run the Guild Bank Sync app on this PC.", 1, 1, 1, true)
  end
  tip:AddLine("Click to open your requests. Drag to move.", 0.6, 0.6, 0.6)
end

--- Shows or hides the button, and remembers the choice. Returns whether it's shown now.
function Minimap.Toggle()
  local saved = ns.db.minimap
  saved.hide = not saved.hide or nil
  if icon then
    if saved.hide then icon:Hide(NAME) else icon:Show(NAME) end
  end
  return not saved.hide
end

ns.On("PLAYER_LOGIN", function()
  ns.db.minimap = ns.db.minimap or {} -- position and whether it's hidden
  local ldb = LibStub and LibStub("LibDataBroker-1.1", true)
  icon = LibStub and LibStub("LibDBIcon-1.0", true)
  if not ldb or not icon then return end
  local launcher = ldb:NewDataObject(NAME, {
    type = "launcher",
    text = "Guild Bank Sync",
    icon = "Interface\\AddOns\\GuildBankSync\\Media\\GuildBankSync",
    OnClick = function() GuildBankSync_Toggle() end,
    OnTooltipShow = Tooltip,
  })
  if launcher then icon:Register(NAME, launcher, ns.db.minimap) end
end)
