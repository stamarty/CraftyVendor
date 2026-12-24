-- Shopping.lua: the temporary Auctionator shopping list ("CV: <recipe>") for the recipe the user chose to buy.
-- The recipe joins the batch with the first purchase from its list.
-- Only one list exists at a time. It is deleted when its purchases are complete, when another recipe is
-- bought, or when the flyout or auction house closes. If the user edited it, it is kept and renamed instead.

local _, ns = ...

local Shopping = {}
ns.Shopping = Shopping

local PREFIX = "CV: "

-- { name, strings = { search strings as created }, needed = { [itemID] = units }, bought = { [itemID] = units },
--   plan = the flyout result row its batch is made from, batch = that batch once the first purchase started it }
local active

local function API()
  return Auctionator and Auctionator.API and Auctionator.API.v1
end

-- Auctionator internals: its public API can create lists but not delete or rename them.
local function ListManager()
  return Auctionator and Auctionator.Shopping and Auctionator.Shopping.ListManager
end

local function SortedCopy(list)
  local copy = {}
  for i, value in ipairs(list) do
    copy[i] = value
  end
  table.sort(copy)
  return copy
end

-- true if the user changed the list's items, false if not, nil if the list no longer exists.
local function IsEdited()
  local ok, items = pcall(API().GetShoppingListItems, ns.CALLER_ID, active.name)
  if not ok then
    return nil
  end
  local now, created = SortedCopy(items), SortedCopy(active.strings)
  if #now ~= #created then
    return true
  end
  for i = 1, #now do
    if now[i] ~= created[i] then
      return true
    end
  end
  return false
end

-- Creates the list and opens it in Auctionator's Shopping tab, which starts its search.
-- mats: { { itemID = n, units = n }, ... }. plan: the flyout result row; its batch starts with the first
-- purchase from this list (just opening the list starts nothing). Returns true, or false and a reason.
function Shopping.Create(recipeName, mats, plan)
  Shopping.Release()
  local api = API()
  if not (api and api.CreateShoppingList and api.ConvertToSearchString) then
    return false, "Auctionator's shopping list API isn't available"
  end

  local strings, needed, bought = {}, {}, {}
  for _, mat in ipairs(mats) do
    local name = ns.ItemName(mat.itemID)
    if not name then
      return false, "item data is still loading, try again"
    end
    strings[#strings + 1] = api.ConvertToSearchString(ns.CALLER_ID,
      { searchString = name, isExact = true, quantity = mat.units })
    needed[mat.itemID] = mat.units
    bought[mat.itemID] = 0
  end

  -- Show the Shopping tab first so it is listening when the new list arrives (as Auctionator's MultiSearch does).
  if AuctionatorTabs_Shopping then
    AuctionatorTabs_Shopping:Click()
  end
  local name = PREFIX .. recipeName
  api.CreateShoppingList(ns.CALLER_ID, name, strings)
  active = { name = name, strings = strings, needed = needed, bought = bought, plan = plan }
  return true
end

-- Removes the temporary list, or keeps it under a new name if the user edited it.
function Shopping.Release()
  if not active then
    return
  end
  -- Buying from this list is over: the batch keeps only what was actually bought.
  if active.batch then
    ns.Batch.FitToPurchases(active.batch)
  end
  local edited = IsEdited()
  local manager = ListManager()
  if edited ~= nil and manager then
    if edited then
      pcall(function()
        local newName = manager:GetUnusedName(active.name:sub(#PREFIX + 1) .. " (edited)")
        manager:GetByName(active.name):Rename(newName)
      end)
    else
      pcall(manager.Delete, manager, active.name)
    end
  end

  -- Auctionator leaves the last searched term in its search box ("%extended search active%" for our
  -- exact-with-quantity terms). Clear it if it is one of ours.
  local searchOptions = AuctionatorShoppingFrame and AuctionatorShoppingFrame.SearchOptions
  if searchOptions and searchOptions.SetSearchTerm and searchOptions.lastSearchTerm then
    for _, term in ipairs(active.strings) do
      if term == searchOptions.lastSearchTerm then
        pcall(searchOptions.SetSearchTerm, searchOptions, "")
        break
      end
    end
  end
  active = nil
end

function Shopping.GetActiveName()
  return active and active.name
end

-- Purchase tracking: Auctionator (and the default UI) confirm commodity purchases with this call;
-- the result arrives as COMMODITY_PURCHASE_SUCCEEDED / FAILED, in order. The total price comes from
-- COMMODITY_PRICE_UPDATED, which the game sends after StartCommoditiesPurchase.
local pending = {}
local lastQuote -- total price of the purchase being confirmed

ns.On("COMMODITY_PRICE_UPDATED", function(_, _, totalPrice)
  if not ns.AnySecret(totalPrice) then
    lastQuote = totalPrice
  end
end)

hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, quantity)
  pending[#pending + 1] = { itemID = itemID, quantity = quantity, cost = lastQuote }
  lastQuote = nil
end)

ns.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  local purchase = table.remove(pending, 1)
  if not purchase then
    return
  end
  local fromList = active and active.bought[purchase.itemID] ~= nil
  -- The first purchase from the list adds its recipe to the batch (opening the list alone adds nothing).
  if fromList and active.plan and not active.batch then
    active.batch = ns.Batch.Start(active.plan)
    active.plan = nil
  end
  ns.Batch.OnAHPurchase(purchase.itemID, purchase.quantity, purchase.cost, fromList and active.batch or nil)
  if not fromList then
    return
  end
  active.bought[purchase.itemID] = active.bought[purchase.itemID] + purchase.quantity
  for itemID, units in pairs(active.needed) do
    if active.bought[itemID] < units then
      return
    end
  end
  ns.Print(("everything on \"%s\" is bought. The shopping list was removed."):format(active.name))
  Shopping.Release()
end)

ns.On("COMMODITY_PURCHASE_FAILED", function()
  table.remove(pending, 1)
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  wipe(pending)
  Shopping.Release()
end)
