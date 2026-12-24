-- Merchant.lua: what vendors sell (price and bundle size), and buying or selling a set number of items.
-- Purchases go one stack at a time, a moment apart, the way the game's own Shift+click buys and the way
-- VendorSniper does it on Forever. Selling uses whole bag stacks, splitting off the last part into a free
-- slot so items the player keeps in stock are never sold.

local _, ns = ...

local Merchant = {}
ns.Merchant = Merchant

local STEP_INTERVAL = 0.3 -- seconds between purchases or sales
local BAGS = { 0, 1, 2, 3, 4 }

-- Purchases and sales are credited to the batch by Batch.lua from bag and gold changes (so buying or selling
-- by hand counts too), not from here.
Merchant.OnChanged = nil  -- function(): merchant opened/closed or a run started/stopped

local merchantOpen = false
local run -- the purchase or sale under way: { step = function() }

-- Merchant data ------------------------------------------------------------------------------------

-- price is for one purchase of `bundle` items; available is -1 for unlimited stock.
local function ItemInfo(index)
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local info = C_MerchantFrame.GetItemInfo(index)
    if info then
      return info.price or 0, math.max(1, info.stackCount or 1), info.numAvailable or -1, info.hasExtendedCost
    end
    return nil
  end
  local _, _, price, stackCount, numAvailable, _, _, extendedCost = GetMerchantItemInfo(index)
  return price or 0, math.max(1, stackCount or 1), numAvailable or -1, extendedCost
end

local function FindIndex(itemID)
  for index = 1, GetMerchantNumItems() do
    if GetMerchantItemID(index) == itemID then
      return index
    end
  end
end

-- Remembers price and bundle size of everything this merchant sells for gold with unlimited stock.
local function CacheMerchant()
  for index = 1, GetMerchantNumItems() do
    local itemID = GetMerchantItemID(index)
    local price, bundle, available, extendedCost = ItemInfo(index)
    if itemID and price and price > 0 and available == -1 and not extendedCost then
      ns.db.vendorItems[itemID] = { price = price, bundle = bundle }
      ns.ItemName(itemID) -- the merchant window has the item loaded, so its name is saved now
    end
  end
end

-- Copper per item for an item seen at a merchant, and its bundle size; nil if never seen.
function Merchant.Known(itemID)
  local item = ns.db.vendorItems[itemID]
  if item then
    return item.price / item.bundle, item.bundle
  end
end

function Merchant.IsOpen()
  return merchantOpen
end

function Merchant.Sells(itemID)
  return merchantOpen and FindIndex(itemID) ~= nil
end

function Merchant.IsBusy()
  return run ~= nil
end

local function Changed()
  if Merchant.OnChanged then
    Merchant.OnChanged()
  end
end

-- Runs ----------------------------------------------------------------------------------------------

local function Stop(reason)
  if not run then
    return
  end
  if reason then
    ns.Print(reason)
  end
  run = nil
  Changed()
end

local function Schedule()
  local current = run
  C_Timer.After(STEP_INTERVAL, function()
    if run == current then
      current.step()
    end
  end)
end

-- Buys each order { itemID, quantity } from the open merchant, in bundles.
function Merchant.Buy(orders)
  if run or not merchantOpen then
    return
  end
  local queue = {}
  for _, order in ipairs(orders) do
    if order.quantity > 0 and FindIndex(order.itemID) then
      queue[#queue + 1] = { itemID = order.itemID, left = order.quantity }
    end
  end
  if #queue == 0 then
    return
  end

  run = {}
  run.step = function()
    if not merchantOpen then
      Stop("stopped buying: the merchant window closed.")
      return
    end
    local order = queue[1]
    if not order then
      Stop()
      return
    end
    local index = FindIndex(order.itemID)
    if not index then
      table.remove(queue, 1)
      Schedule()
      return
    end
    local price, bundle = ItemInfo(index)
    local most = GetMerchantItemMaxStack and GetMerchantItemMaxStack(index) or bundle
    most = math.max(bundle, most - most % bundle)
    -- Whole bundles only; a remainder smaller than a bundle still needs one bundle.
    local amount = math.min(order.left, most)
    amount = math.ceil(amount / bundle) * bundle
    local cost = amount / bundle * price
    if cost > GetMoney() then
      Stop("stopped buying: not enough gold.")
      return
    end
    BuyMerchantItem(index, amount)
    order.left = order.left - amount
    if order.left <= 0 then
      table.remove(queue, 1)
    end
    Schedule()
  end
  Changed()
  run.step()
end

-- The largest stack of the item that is no bigger than `most`, or else any stack of it.
local function FindStack(itemID, most)
  local fits, any
  for _, bag in ipairs(BAGS) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID == itemID and not info.isLocked then
        local stack = { bag = bag, slot = slot, count = info.stackCount }
        any = any or stack
        if info.stackCount <= most and (not fits or info.stackCount > fits.count) then
          fits = stack
        end
      end
    end
  end
  return fits or any
end

local function AnyLocked(itemID)
  for _, bag in ipairs(BAGS) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID == itemID and info.isLocked then
        return true
      end
    end
  end
  return false
end

local function FreeSlot()
  for _, bag in ipairs(BAGS) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      if not C_Container.GetContainerItemInfo(bag, slot) then
        return bag, slot
      end
    end
  end
end

-- Sells exactly `quantity` of an item to the open merchant (fewer if the bags hold fewer).
function Merchant.Sell(itemID, quantity)
  if run or not merchantOpen or quantity <= 0 then
    return
  end
  local left = quantity
  run = {}
  run.step = function()
    if not merchantOpen then
      Stop("stopped selling: the merchant window closed.")
      return
    end
    if left <= 0 then
      Stop()
      return
    end
    if CursorHasItem() or AnyLocked(itemID) then
      Schedule() -- an earlier sale or split is still settling
      return
    end
    local stack = FindStack(itemID, left)
    if not stack then
      Stop()
      return
    end
    if stack.count <= left then
      C_Container.UseContainerItem(stack.bag, stack.slot)
      left = left - stack.count
    else
      -- Split the part to sell into a free slot; it is sold on the next step.
      local bag, slot = FreeSlot()
      if not bag then
        Stop(("stopped selling: a free bag slot is needed to sell part of a stack (%d left)."):format(left))
        return
      end
      C_Container.SplitContainerItem(stack.bag, stack.slot, left)
      C_Container.PickupContainerItem(bag, slot)
    end
    Schedule()
  end
  Changed()
  run.step()
end

-- Events --------------------------------------------------------------------------------------------

ns.On("MERCHANT_SHOW", function()
  merchantOpen = true
  CacheMerchant()
  Changed()
end)

ns.On("MERCHANT_UPDATE", function()
  if merchantOpen then
    CacheMerchant()
  end
end)

ns.On("MERCHANT_CLOSED", function()
  merchantOpen = false
  run = nil
  Changed()
end)

ns.On("UI_ERROR_MESSAGE", function(_, _, message)
  if run and not ns.AnySecret(message) then
    Stop("stopped: " .. tostring(message))
  end
end)

ns.On("ADDON_ACTION_BLOCKED", function(_, addon)
  if run and addon == "CraftyVendor" then
    Stop("the game blocked the next step. Click the button again to continue.")
  end
end)
