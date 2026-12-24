-- Bags.lua: bag space maths. How many free slots the bags have, how many slots items take, and how many
-- crafts' worth of materials and crafted items fit.

local _, ns = ...

local Bags = {}
ns.Bags = Bags

local BAGS = { 0, 1, 2, 3, 4 }

-- Free slots in ordinary bags (profession bags that only hold certain items are left out).
function Bags.FreeSlots()
  local free = 0
  for _, bag in ipairs(BAGS) do
    local slots, family = C_Container.GetContainerNumFreeSlots(bag)
    if family == 0 then
      free = free + (slots or 0)
    end
  end
  return free
end

-- Units of an item inside the bags. Unlike C_Item.GetItemCount, this leaves out equipped items, such as
-- crafted bags in use in the bag slots.
function Bags.CountInBags(itemID)
  local count = 0
  for _, bag in ipairs(BAGS) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID == itemID then
        count = count + (info.stackCount or 1)
      end
    end
  end
  return count
end

-- How many of an item fit in one slot. Unknown items count as 1 (the safe guess) until the game has
-- loaded them (the request makes GET_ITEM_INFO_RECEIVED follow).
function Bags.StackSize(itemID)
  local size
  if C_Item.GetItemMaxStackSizeByID then
    size = C_Item.GetItemMaxStackSizeByID(itemID)
  end
  size = size or select(8, C_Item.GetItemInfo(itemID))
  if not size or size < 1 then
    C_Item.RequestLoadItemDataByID(itemID)
    return 1
  end
  return size
end

-- Slots needed to hold { [itemID] = units }.
function Bags.SlotsFor(counts)
  local slots = 0
  for itemID, units in pairs(counts) do
    if units > 0 then
      slots = slots + math.ceil(units / Bags.StackSize(itemID))
    end
  end
  return slots
end

-- How many slots a batch needs is found by simulating it, craft by craft, rather than with a formula: the
-- materials for the crafts go into the bags, then every craft is made in order, one at a time (intermediates
-- first, deepest first, then the recipe itself), taking its reagents out and putting what it makes in. The
-- most slots in use at any moment is what the bags must hold. This works for any mix of materials: ones the
-- final craft uses directly, ones shared between crafts, crafts making more than one, and items stacking to
-- different sizes (a material's slot only frees up once its whole stack is used, while each new stack of what
-- is made needs a slot at once). One slot of slack is added on top: a mail attachment or vendor stack can bring a
-- few more than planned. Real bags still differ a little from the simulation (see README, Known issues).
local SLACK = 1
Bags.SLACK = SLACK

-- Selling as you craft: the crafted items only ever need about this many slots before they are sold.
Bags.SELL_BUFFER_SLOTS = 10

-- A plan is what one final craft involves:
--   materials = { [itemID] = { perCraft = units bought per final craft, bundle = vendor bundle size or 1 } }
--   crafts    = { { itemID, outputQuantity, perCraft = crafts of it per final craft,
--                   reagents = { { itemID, quantity }, ... } }, ... } in crafting order, the final craft last
--   output    = the final craft's item

-- Everything one craft uses, AH and vendor materials alike: { { itemID, quantity }, ... } from a Calc craft.
function Bags.Reagents(craft)
  local list = {}
  for _, mat in ipairs(craft.materials or {}) do
    list[#list + 1] = { itemID = mat.itemID, quantity = mat.quantity }
  end
  for _, mat in ipairs(craft.vendorMats or {}) do
    list[#list + 1] = { itemID = mat.itemID, quantity = mat.quantity }
  end
  return list
end

-- The plan of a flyout result row r (see Flyout.lua Evaluate).
function Bags.PlanFor(r)
  local p = r.peak
  local planned = math.max(1, p.crafts)
  local plan = { materials = {}, crafts = {}, output = r.outputItemID }
  local function AddMaterial(itemID, units, bundle)
    local m = plan.materials[itemID] or { perCraft = 0, bundle = 1 }
    m.perCraft = m.perCraft + units / planned
    m.bundle = math.max(m.bundle, bundle or 1)
    plan.materials[itemID] = m
  end
  for _, bought in ipairs(p.ah) do
    AddMaterial(bought.itemID, bought.units)
  end
  for _, bought in ipairs(p.vendor) do
    local _, bundle = ns.Merchant.Known(bought.itemID)
    AddMaterial(bought.itemID, bought.units, bundle)
  end
  for _, made in ipairs(p.intermediates) do
    local craft = r.problem.sources[made.itemID].craft
    plan.crafts[#plan.crafts + 1] = { itemID = made.itemID, outputQuantity = craft.outputQuantity or 1,
      perCraft = made.crafts / planned, reagents = Bags.Reagents(craft), depth = craft.depth or 1 }
  end
  table.sort(plan.crafts, function(a, b) return a.depth > b.depth end)
  plan.crafts[#plan.crafts + 1] = { itemID = r.outputItemID, outputQuantity = r.outputQuantity, perCraft = 1,
    reagents = Bags.Reagents(r.problem.recipe) }
  return plan
end

-- Simulates a plan from given bag contents and returns the most slots in use at any moment (no slack), and the
-- slots in use at the start. Options:
--   start:   { [itemID] = units } of the plan's items already in the bags (its crafted item left out)
--   add:     { [itemID] = units } put in at the start (taken from the mail, bought from a vendor)
--   targets: { [craft index] = how many to make }; each craft makes as many as that, or as its reagents allow
--   afterIntermediates: only count from when the intermediates are made (converting at the mailbox, the raw
--     materials only pass through the bags)
-- With the "Sell as I craft" setting on, the crafted items never take more than SELL_BUFFER_SLOTS.
function Bags.Simulate(plan, options)
  local stacks, counts, total = {}, {}, 0
  local function Stack(itemID)
    local size = stacks[itemID]
    if not size then
      size = Bags.StackSize(itemID)
      stacks[itemID] = size
    end
    return size
  end
  local function Slots(itemID)
    local count = counts[itemID] or 0
    return count > 0 and math.ceil(count / Stack(itemID)) or 0
  end
  local function Add(itemID, units)
    local before = Slots(itemID)
    counts[itemID] = math.max(0, (counts[itemID] or 0) + units)
    total = total + Slots(itemID) - before
  end

  for itemID, units in pairs(options.start or {}) do
    if itemID ~= plan.output then
      Add(itemID, units)
    end
  end
  local startSlots = total
  for itemID, units in pairs(options.add or {}) do
    Add(itemID, units)
  end

  local tracking = not options.afterIntermediates
  local peak = tracking and total or 0
  local sellCap = ns.db.sellAsCraft and Bags.SELL_BUFFER_SLOTS * Stack(plan.output) or nil
  for index, craft in ipairs(plan.crafts) do
    local final = index == #plan.crafts
    if final and not tracking then
      tracking = true
      peak = total
    end
    -- As many as wanted, or as the reagents in the bags allow.
    local count = math.max(0, (options.targets or {})[index] or 0)
    for _, reagent in ipairs(craft.reagents) do
      if reagent.quantity > 0 then
        count = math.min(count, math.floor((counts[reagent.itemID] or 0) / reagent.quantity))
      end
    end
    for _ = 1, count do
      for _, reagent in ipairs(craft.reagents) do
        Add(reagent.itemID, -reagent.quantity)
      end
      if final and sellCap then
        Add(craft.itemID, math.max(0, math.min(craft.outputQuantity, sellCap - (counts[craft.itemID] or 0))))
      else
        Add(craft.itemID, craft.outputQuantity)
      end
      if tracking and total > peak then
        peak = total
      end
    end
  end
  return peak, startSlots
end

-- Units of each material bought for `crafts` final crafts (vendor items in whole bundles).
function Bags.MaterialsFor(plan, crafts)
  local units = {}
  for itemID, m in pairs(plan.materials) do
    local amount = math.ceil(m.perCraft * crafts - 1e-6)
    if m.bundle > 1 then
      amount = math.ceil(amount / m.bundle) * m.bundle
    end
    units[itemID] = amount
  end
  return units
end

-- How many of each craft `crafts` final crafts need: { [craft index] = count }.
function Bags.TargetsFor(plan, crafts)
  local targets = {}
  for index, craft in ipairs(plan.crafts) do
    targets[index] = index == #plan.crafts and crafts or math.ceil(craft.perCraft * crafts - 1e-6)
  end
  return targets
end

-- Most slots in use while making `crafts` final crafts from scratch, plus the slack.
function Bags.PeakSlots(plan, crafts)
  if crafts <= 0 then
    return 0
  end
  local peak = Bags.Simulate(plan, {
    add = Bags.MaterialsFor(plan, crafts),
    targets = Bags.TargetsFor(plan, crafts),
  })
  return peak + SLACK
end

-- The most crafts (up to maxCrafts) that fit in `free` slots.
function Bags.CraftsThatFit(plan, maxCrafts, free)
  -- More crafts never need fewer slots, so search for the largest that fits.
  local low, high = 0, maxCrafts
  while low < high do
    local mid = math.ceil((low + high) / 2)
    if Bags.PeakSlots(plan, mid) <= free then
      low = mid
    else
      high = mid - 1
    end
  end
  return low
end
