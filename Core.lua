-- Core.lua: saved settings, a small event dispatcher and the /cv slash command for Crafty Vendor.
-- Other files register for game events with ns.On(event, handler).

local addonName, ns = ...

ns.CALLER_ID = "CraftyVendor" -- callerID passed to every Auctionator.API.v1 call

-- Account-wide settings. New options only need a default here.
-- ns.db.maxCrafts (optional craft limit) has no default: nil means no limit.
ns.DEFAULTS = {
  minProfit = 0,          -- copper; recipes below this peak profit are hidden
  priceOverrides = {},    -- [itemID] = copper per unit, for AH materials Auctionator can't see
  flyoutOpen = false,     -- remembered open/closed state of the flyout
  useGold = true,         -- never recommend spending more than the character's gold
  craftIntermediates = true, -- craft materials (bolts from cloth...) when cheaper than buying them
  showHidden = false,     -- show the "N recipes hidden" line with reasons on hover
  noVendorLeftovers = true, -- only plan craft counts that use whole vendor bundles (e.g. spices sold in 5s)
  useRounds = true,       -- collect from the mail only what fits in the bags, and work the batch in rounds
  showBagSpace = true,    -- show how many bag slots a recipe's batch needs
  sellAsCraft = false,    -- rounds keep room for only ~10 slots of crafted items (sold as you go)
  convertAtMailbox = true, -- rounds: make station-free, denser intermediates at the mailbox between collects
  vendorItems = {},       -- [itemID] = { price = <copper per bundle>, bundle = n }, seen at merchants
  itemNames = {},         -- [itemID] = name, so names show before the game has the item cached
  workflowPos = nil,      -- saved position of the workflow panel
  summaryFrame = nil,     -- saved position and size of the session summary window
  products = {},          -- [product name] = totals of finished batches, all characters (see Products.lua)
  craftSound = true,      -- ring the auction house bell whenever crafting stops
  showAlts = true,        -- also show recipes the account's other characters know (see Recipes.lua)
  characters = {},        -- ["Name-Realm"] = { name, realm, faction, class, money, recipes, updated }
}

-- Per-character state.
ns.CHAR_DEFAULTS = {
  recipes = {},   -- [recipeID] = recipe read from the profession window (see Recipes.lua)
  batches = {},   -- the batch's recipes, each with its own counts (see Batch.lua); survives reloads
  batchLog = {},  -- finished batches
  products = {},  -- [product name] = totals of this character's finished batches (see Products.lua)
  session = nil,  -- current session (see Session.lua)
  history = {},   -- previous sessions, oldest first
}

-- Forever hides some event values in combat ("secret" values). Any code reading event arguments
-- checks them with this first.
function ns.AnySecret(...)
  if not issecretvalue then
    return false
  end
  for i = 1, select("#", ...) do
    if issecretvalue((select(i, ...))) then
      return true
    end
  end
  return false
end

-- An item's name. GetItemNameByID only reads the game's local cache and never asks the server, so names
-- are also saved here, and an unknown item is requested from the server (GET_ITEM_INFO_RECEIVED follows).
-- Returns nil if the name isn't known yet.
function ns.ItemName(itemID)
  local name = C_Item.GetItemNameByID(itemID)
  if name then
    if ns.db then
      ns.db.itemNames[itemID] = name
    end
    return name
  end
  C_Item.RequestLoadItemDataByID(itemID)
  return ns.db and ns.db.itemNames[itemID]
end

-- Colour for estimated amounts (as opposed to real spend and sales), so they stand out.
ns.ESTIMATE_COLOR = "|cff66ccff"

-- Money with coin icons, like Auctionator and the default UI. Negative amounts get a minus sign.
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

function ns.Money(copper)
  copper = math.floor((copper or 0) + 0.5)
  if copper == 0 then
    return "0" .. COPPER_ICON
  elseif copper < 0 then
    return "-" .. GetMoneyString(-copper, true)
  end
  return GetMoneyString(copper, true)
end

-- Unit prices. An average over several listings can fall between two coppers; it is shown rounded to the
-- nearest copper (totals are always exact).
function ns.UnitMoney(copper)
  return ns.Money(copper)
end

-- Backdrop of the addon's windows, the same as AllTheThings' windows.
ns.BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

-- A scroll area with the game's modern scroll bar, like Auctionator's, or the classic template (which needs a
-- global name) if that isn't available.
function ns.CreateScroll(parent, fallbackName)
  local scroll = CreateFrame("ScrollFrame", nil, parent)
  if ScrollUtil and ScrollUtil.InitScrollFrameWithScrollBar then
    local ok, bar = pcall(CreateFrame, "EventFrame", nil, parent, "WowTrimScrollBar")
    if ok and bar then
      bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
      bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
      if pcall(ScrollUtil.InitScrollFrameWithScrollBar, scroll, bar) then
        return scroll
      end
      bar:Hide()
    end
  end
  scroll:Hide()
  return CreateFrame("ScrollFrame", fallbackName, parent, "UIPanelScrollFrameTemplate")
end

function ns.Print(text)
  print("|cff33ff99Crafty Vendor|r: " .. text)
end

local function ApplyDefaults(db, defaults)
  for key, value in pairs(defaults) do
    if db[key] == nil then
      if type(value) == "table" then
        db[key] = CopyTable(value)
      else
        db[key] = value
      end
    end
  end
  return db
end

local frame = CreateFrame("Frame")
local handlers = {}

-- Calls handler(event, ...) whenever the event fires, once settings are loaded.
function ns.On(event, handler)
  if not handlers[event] then
    handlers[event] = {}
    frame:RegisterEvent(event)
  end
  table.insert(handlers[event], handler)
end

frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, ...)
  if event == "ADDON_LOADED" then
    if ... == addonName then
      CraftyVendorDB = ApplyDefaults(CraftyVendorDB or {}, ns.DEFAULTS)
      CraftyVendorCharDB = ApplyDefaults(CraftyVendorCharDB or {}, ns.CHAR_DEFAULTS)
      ns.db = CraftyVendorDB
      ns.charDB = CraftyVendorCharDB
    end
    return
  end
  if not ns.db then
    return
  end
  for _, handler in ipairs(handlers[event]) do
    handler(event, ...)
  end
end)

SLASH_CRAFTYVENDOR1 = "/cv"
SLASH_CRAFTYVENDOR2 = "/craftyvendor"
SlashCmdList.CRAFTYVENDOR = function(input)
  local command = strtrim(input or ""):lower()
  if command == "tasks" then
    ns.Workflow.Toggle()
    return
  elseif command == "summary" then
    ns.Summary.Toggle()
    return
  elseif command == "options" or command == "config" then
    ns.Options.Open()
    return
  elseif command == "debug" then
    ns.Batch.Debug()
    return
  elseif command:match("^forget ") then
    local name = strtrim(command:sub(8))
    local removed = ns.Recipes.Forget(name)
    ns.Print(removed > 0 and ("forgot %s's recipes."):format(name)
      or ("no other character called %s is saved."):format(name))
    ns.Flyout.RequestRefresh()
    return
  end
  for _, option in ipairs(ns.Flyout.OPTIONS) do
    if command == option.command then
      ns.Flyout.SetOption(option.key, not ns.db[option.key])
      ns.Print(("%s is now %s."):format(option.label, ns.db[option.key] and "on" or "off"))
      return
    end
  end

  local count = 0
  for _ in pairs(ns.charDB.recipes) do
    count = count + 1
  end
  ns.Print(("%d known recipes saved. Open the auction house and click the coin tab on its right edge."):format(count))
  print("   /cv tasks - show or hide the batch window")
  print("   /cv summary - show or hide the session summary")
  print("   /cv options - open the Crafty Vendor options")
  print("   /cv forget <name> - stop showing a deleted character's recipes")
  print("   /cv debug - print what the batch knows about each craft")
  for _, option in ipairs(ns.Flyout.OPTIONS) do
    print(("   /cv %s - %s (%s)"):format(option.command, option.label, ns.db[option.key] and "on" or "off"))
  end
end
