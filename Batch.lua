-- Batch.lua: the batch, the steps from buying materials to selling the crafts, for every recipe in it.
-- The player sees one batch; inside, each recipe is its own entry (called a batch in this file) with its own
-- counts. A recipe joins with the first purchase from its "Buy on AH" shopping list (not with the click
-- itself). Each step ticks itself off when its game event is seen, and the player can tick any step by hand.
-- Everything is saved per character, so it survives reloads.
--
-- Steps, in order: buy (AH), mail, vendor (skipped if no vendor materials), station (skipped if the recipes
-- need no crafting station), craft, sell. Finishing logs the batch for the session summary.

local _, ns = ...

local Batch = {}
ns.Batch = Batch

Batch.STEPS = { "buy", "mail", "vendor", "station", "craft", "sell" }

Batch.OnChanged = nil -- function(), set by Workflow.lua

local function Changed()
  if Batch.OnChanged then
    Batch.OnChanged()
  end
end

local function Count(itemID)
  return C_Item.GetItemCount(itemID)
end

-- The final craft (the recipe itself) is always last.
local function FinalCraft(b)
  return b.crafts[#b.crafts]
end

-- The list of open batches. (Older versions kept a single batch in charDB.batch.)
function Batch.All()
  local charDB = ns.charDB
  if not charDB then
    return {}
  end
  if charDB.batch then
    charDB.batches = charDB.batches or {}
    table.insert(charDB.batches, charDB.batch)
    charDB.batch = nil
  end
  charDB.batches = charDB.batches or {}
  return charDB.batches
end

-- True if the batch has any recipe in it.
function Batch.IsOpen()
  return #Batch.All() > 0
end

-- Starting --------------------------------------------------------------------------------------------

-- Starts a batch from a flyout result row (see Flyout.lua Evaluate) when the first purchase from its shopping
-- list goes through. Returns the batch.
function Batch.Start(r)
  local saved = ns.charDB.recipes
  local b = {
    name = r.name,
    plannedCrafts = r.peak.crafts,
    outputItemID = r.outputItemID,
    outputQuantity = r.outputQuantity,
    sellPrice = r.revenue / r.outputQuantity,
    created = time(),
    ah = {}, vendor = {}, crafts = {}, requirements = {}, done = {},
    spentAH = 0, spentVendor = 0, revenue = 0, made = 0, sold = 0,
  }
  for _, bought in ipairs(r.peak.ah) do
    table.insert(b.ah, { itemID = bought.itemID, units = bought.units, bought = 0, baseline = Count(bought.itemID) })
  end
  for _, bought in ipairs(r.peak.vendor) do
    local _, bundle = ns.Merchant.Known(bought.itemID)
    table.insert(b.vendor, { itemID = bought.itemID, units = bought.units, price = bought.price, bundle = bundle or 1,
      bought = 0 })
  end

  -- Intermediates first, deepest first, then the recipe itself.
  local intermediates = {}
  for _, made in ipairs(r.peak.intermediates) do
    local craft = r.problem.sources[made.itemID].craft
    table.insert(intermediates, { recipeID = craft.recipeID, itemID = made.itemID, count = made.crafts,
      depth = craft.depth or 1, reagents = ns.Bags.Reagents(craft), outputQuantity = craft.outputQuantity })
  end
  table.sort(intermediates, function(a, c) return a.depth > c.depth end)
  table.insert(intermediates, { recipeID = r.recipeID, itemID = r.outputItemID, count = r.peak.crafts, depth = 0,
    reagents = ns.Bags.Reagents(r.problem.recipe), outputQuantity = r.outputQuantity })

  -- Units of each item one final craft puts in the bags (its share of materials, intermediates and the crafted
  -- item). Used by ConvertMode; working in rounds also needs it, which batches saved by old versions lack.
  local planned = math.max(1, r.peak.crafts)
  b.perCraft = { [r.outputItemID] = r.outputQuantity }
  for _, list in ipairs({ r.peak.ah, r.peak.vendor }) do
    for _, bought in ipairs(list) do
      b.perCraft[bought.itemID] = (b.perCraft[bought.itemID] or 0) + bought.units / planned
    end
  end
  for _, craft in ipairs(intermediates) do
    if craft.depth > 0 then
      b.perCraft[craft.itemID] = (b.perCraft[craft.itemID] or 0) + craft.count * craft.outputQuantity / planned
    end
  end
  b.outputBaseline = ns.Bags.CountInBags(r.outputItemID) -- crafted items already in the bags, never sold

  local seenRequirement = {}
  for _, craft in ipairs(intermediates) do
    local recipe = saved[craft.recipeID] or {}
    table.insert(b.crafts, {
      recipeID = craft.recipeID, itemID = craft.itemID, name = recipe.name or r.name, count = craft.count, done = 0,
      professionID = recipe.professionID, professionName = recipe.professionName, reagents = craft.reagents,
      outputQuantity = craft.outputQuantity,
    })
    for _, requirement in ipairs(recipe.requirements or {}) do
      if not seenRequirement[requirement] then
        seenRequirement[requirement] = true
        table.insert(b.requirements, requirement)
      end
    end
  end

  b.done.vendor = #b.vendor == 0
  b.done.station = #b.requirements == 0
  b.estimate = r.peak.profit
  local all = Batch.All()
  table.insert(all, b)
  ns.Session.AddBatch(r.peak.profit)
  if #all > 1 then
    ns.Print(("added %s to your batch."):format(b.name))
  end
  Changed()
  ns.Workflow.Show()
  return b
end

-- Finishes a resize that stopped halfway (an error in an early 0.1.0 build shrank the counts but not the plan).
-- Only matters for batches saved by that build.
function Batch.RepairResize(b)
  local final = FinalCraft(b)
  if not (final and b.plannedCrafts and final.count < b.plannedCrafts) then
    return
  end
  b.plannedCrafts = final.count
  local vendorCost = 0
  for _, entry in ipairs(b.vendor) do
    vendorCost = vendorCost + entry.units * (entry.price or 0)
  end
  local old = b.estimate or 0
  b.estimate = final.count * b.outputQuantity * b.sellPrice - b.spentAH - vendorCost
  ns.Session.AdjustEstimate(b, b.estimate - old)
end

ns.On("PLAYER_ENTERING_WORLD", function()
  for _, b in ipairs(Batch.All()) do
    Batch.RepairResize(b)
  end
end)

-- Resizes a recipe in the batch to what was actually bought on the AH, once its shopping list closes (the
-- player may buy less than the plan, e.g. 100 of 1180). The crafts become what the bought materials cover, and
-- the intermediates, vendor materials and estimate shrink to match. A recipe that got too little for even one
-- craft leaves the batch (what was bought stays in the mail). Returns true if anything changed.
function Batch.FitToPurchases(b)
  local all = Batch.All()
  local index
  for i, other in ipairs(all) do
    if other == b then index = i end
  end
  if not index or b.plannedCrafts <= 0 then
    return false
  end
  local final = FinalCraft(b)
  Batch.RepairResize(b)
  local planned = b.plannedCrafts
  local crafts = planned
  for _, entry in ipairs(b.ah) do
    if entry.units > 0 then
      crafts = math.min(crafts, math.floor(math.min(entry.bought, entry.units) * planned / entry.units + 1e-6))
    end
  end
  if crafts >= planned then
    return false
  end

  if crafts <= 0 then
    table.remove(all, index)
    ns.Print(("you didn't buy enough for one %s, so it was taken out of the batch. What you bought waits in the mail.")
      :format(b.name))
    Changed()
    return true
  end

  local function Scale(units)
    return math.ceil(units * crafts / planned - 1e-6)
  end
  for _, entry in ipairs(b.ah) do
    entry.units = Scale(entry.units)
  end
  local vendorCost = 0
  for _, entry in ipairs(b.vendor) do
    local bundle = math.max(1, entry.bundle or 1)
    entry.units = math.ceil(Scale(entry.units) / bundle) * bundle
    vendorCost = vendorCost + entry.units * (entry.price or 0)
  end
  for _, craft in ipairs(b.crafts) do
    craft.count = Scale(craft.count)
  end
  final.count = crafts
  b.plannedCrafts = crafts

  -- New estimate from what was really paid on the AH, the vendor materials still to buy and the vendor sale.
  local old = b.estimate or 0
  b.estimate = crafts * b.outputQuantity * b.sellPrice - b.spentAH - vendorCost
  ns.Session.AdjustEstimate(b, b.estimate - old)
  ns.Print(("you bought enough for %d of the %d %s planned, so the batch is now %d crafts.")
    :format(crafts, planned, b.name, crafts))
  Batch.Update()
  return true
end

-- Progress ----------------------------------------------------------------------------------------------

-- How many crafted items the sell step should sell in all.
function Batch.SellTarget(b)
  local final = FinalCraft(b)
  return math.max(b.made, final.done * b.outputQuantity)
end

-- How many can be sold right now: crafted and not yet sold, and actually inside the bags (above what the
-- player already had when the batch started; equipped items, like bags in use, never count).
function Batch.Sellable(b)
  local inBags = math.max(0, ns.Bags.CountInBags(b.outputItemID) - (b.outputBaseline or 0))
  return math.max(0, math.min(Batch.SellTarget(b) - b.sold, inBags))
end

-- Units of an item that crafting has used up so far.
function Batch.Consumed(b, itemID)
  local used = 0
  for _, craft in ipairs(b.crafts) do
    for _, reagent in ipairs(craft.reagents or {}) do
      if reagent.itemID == itemID then
        used = used + craft.done * reagent.quantity
      end
    end
  end
  return used
end

-- Units of an AH material collected from the mail so far: what is in the bags for the batch plus what
-- crafting has already used.
function Batch.MailCount(b, entry)
  return math.max(0, Count(entry.itemID) - entry.baseline) + Batch.Consumed(b, entry.itemID)
end

-- Final crafts the collected AH materials cover.
function Batch.CollectedCrafts(b)
  local crafts = b.plannedCrafts
  for _, entry in ipairs(b.ah) do
    if entry.units > 0 then
      crafts = math.min(crafts, math.floor(Batch.MailCount(b, entry) * b.plannedCrafts / entry.units + 1e-6))
    end
  end
  return crafts
end

-- Vendor units to have bought by now: all of them, or (working in rounds) enough for the crafts the
-- collected materials cover and the bags have room for, in whole bundles.
function Batch.VendorTarget(b, entry)
  if not (ns.db.useRounds and b.perCraft) then
    return entry.units
  end
  local crafts = Batch.CollectedCrafts(b)
  -- The crafts the bags can hold right now (what is made so far plus this round, which counts the
  -- materials and vendor items already in the bags).
  local fits = FinalCraft(b).done + (Batch.NextRound(b))
  local wanted
  if fits < crafts then
    -- Short of room: whole bundles only for the crafts that fit, never one bundle too many.
    wanted = math.floor(fits * entry.units / b.plannedCrafts + 1e-6)
    wanted = math.floor(wanted / entry.bundle) * entry.bundle
  else
    wanted = math.ceil(crafts * entry.units / b.plannedCrafts - 1e-6)
    wanted = math.ceil(wanted / entry.bundle) * entry.bundle
  end
  return math.min(entry.units, wanted)
end

-- Final crafts the AH materials now in the bags cover (not counting what crafting has already used).
function Batch.CraftsInBags(b)
  local crafts = math.huge
  for _, entry in ipairs(b.ah) do
    if entry.units > 0 then
      local inBags = math.max(0, Count(entry.itemID) - entry.baseline)
      crafts = math.min(crafts, math.floor(inBags * b.plannedCrafts / entry.units + 1e-6))
    end
  end
  return crafts == math.huge and 0 or crafts
end

-- Units per final craft of each AH material that the intermediate crafts use up (from the batch's crafts list).
local function UsedByIntermediates(b)
  local used = {}
  local planned = math.max(1, b.plannedCrafts)
  for i = 1, #b.crafts - 1 do
    local craft = b.crafts[i]
    for _, reagent in ipairs(craft.reagents or {}) do
      used[reagent.itemID] = (used[reagent.itemID] or 0) + craft.count * reagent.quantity / planned
    end
  end
  return used
end

-- The batch's plan for the bag simulation (see Bags.PlanFor): what one final craft buys, and every craft in
-- order with what it uses and makes. Works for batches saved by older versions too (the output quantity of an
-- intermediate is then worked out from its per-craft amount).
function Batch.Plan(b)
  local planned = math.max(1, b.plannedCrafts)
  local plan = { materials = {}, crafts = {}, output = b.outputItemID }
  for _, entry in ipairs(b.ah) do
    local m = plan.materials[entry.itemID] or { perCraft = 0, bundle = 1 }
    m.perCraft = m.perCraft + entry.units / planned
    plan.materials[entry.itemID] = m
  end
  for _, entry in ipairs(b.vendor) do
    local m = plan.materials[entry.itemID] or { perCraft = 0, bundle = 1 }
    m.perCraft = m.perCraft + entry.units / planned
    m.bundle = math.max(m.bundle, entry.bundle or 1)
    plan.materials[entry.itemID] = m
  end
  for index, craft in ipairs(b.crafts) do
    local final = index == #b.crafts
    local outputQuantity = craft.outputQuantity
    if not outputQuantity then
      if final then
        outputQuantity = b.outputQuantity
      elseif b.perCraft and b.perCraft[craft.itemID] and craft.count > 0 then
        outputQuantity = math.max(1, math.floor(b.perCraft[craft.itemID] * planned / craft.count + 0.5))
      else
        outputQuantity = 1
      end
    end
    plan.crafts[#plan.crafts + 1] = { itemID = craft.itemID, outputQuantity = outputQuantity,
      perCraft = final and 1 or craft.count / planned, reagents = craft.reagents or {} }
  end
  return plan
end

-- Convert at the mailbox: true when every intermediate needs no crafting station and the intermediates pack
-- tighter than the AH materials they are made from (e.g. 20 bolts in a slot hold 40 cloth). The materials then
-- only pass through the bags: collect what fits, make the intermediates on the spot, collect again.
function Batch.ConvertMode(b)
  if not (ns.db.useRounds and ns.db.convertAtMailbox and b.perCraft) or #b.crafts < 2 then
    return false
  end
  local saved = ns.charDB.recipes
  local madeSlots = 0
  for i = 1, #b.crafts - 1 do
    local recipe = saved[b.crafts[i].recipeID]
    if not (recipe and recipe.requirements) or #recipe.requirements > 0 then
      return false -- needs a station (or the requirements aren't known yet)
    end
    madeSlots = madeSlots + (b.perCraft[b.crafts[i].itemID] or 0) / ns.Bags.StackSize(b.crafts[i].itemID)
  end
  -- Only the AH materials the intermediates are made from: one the final craft uses directly (Linen Cloth in
  -- Rough Dynamite) takes the same room either way. Rough Stone into Rough Blasting Powder (both stack to 20)
  -- saves nothing, so it isn't converted.
  local used = UsedByIntermediates(b)
  local rawSlots = 0
  for _, entry in ipairs(b.ah) do
    rawSlots = rawSlots + (used[entry.itemID] or 0) / ns.Bags.StackSize(entry.itemID)
  end
  return madeSlots < rawSlots - 1e-9
end

-- What a round of a batch would put through the bags, from what is in them now. For `total` final crafts in
-- all (made so far plus this round): the batch's items now in the bags, what the mail still has to give and
-- the vendor materials still to buy for them, and how many of each craft are still to make.
-- Materials taken from the mail by hand, uneven collecting or leftovers are all part of `start`, so the round
-- is worked out from the real bags, not from the plan.
local function RoundInput(b, plan, total)
  local start = {}
  for itemID in pairs(plan.materials) do
    start[itemID] = Count(itemID)
  end
  for _, craft in ipairs(plan.crafts) do
    if craft.itemID ~= b.outputItemID then
      start[craft.itemID] = Count(craft.itemID)
    end
  end
  local add = {}
  for _, entry in ipairs(b.ah) do
    local collected = Batch.MailCount(b, entry)
    local want = math.ceil(total * entry.units / b.plannedCrafts - 1e-6)
    add[entry.itemID] = math.max(0, math.min(entry.units - collected, want - collected))
  end
  for _, entry in ipairs(b.vendor) do
    local bundle = math.max(1, entry.bundle or 1)
    local want = math.ceil(total * entry.units / b.plannedCrafts - 1e-6)
    local toBuy = math.max(0, want - entry.bought)
    add[entry.itemID] = (add[entry.itemID] or 0) + math.ceil(toBuy / bundle) * bundle
  end
  local targets = ns.Bags.TargetsFor(plan, total)
  for index, craft in ipairs(b.crafts) do
    targets[index] = math.max(0, (targets[index] or 0) - craft.done)
  end
  return { start = start, add = add, targets = targets }
end

-- The other recipes in the batch share the bags. Each one's collected materials that aren't crafted yet will
-- still need room as they become crafted items (and for vendor materials not bought yet), on top of the slots
-- they take now. Returns the free slots those need, which this recipe's round must leave alone. Worked out by
-- simulating the other recipe's crafting from what is in the bags now.
function Batch.ReservedByOthers(b)
  local reserved = 0
  for _, other in ipairs(Batch.All()) do
    if other ~= b and other.perCraft then
      local collected = Batch.CollectedCrafts(other)
      if collected > FinalCraft(other).done then
        local plan = Batch.Plan(other)
        local input = RoundInput(other, plan, collected)
        for _, entry in ipairs(other.ah) do
          input.add[entry.itemID] = nil -- nothing more from the mail: only what is collected
        end
        local peak, startSlots = ns.Bags.Simulate(plan, input)
        reserved = reserved + math.max(0, peak - startSlots)
      end
    end
  end
  return reserved
end

-- Rounds. Returns:
--   crafts: final crafts this round holds (counting what is already collected for them)
--   take:   { [itemID] = units } to take from the mail now
--   convert: whether the round works by converting at the mailbox (see ConvertMode)
--   wanted: { [itemID] = units } the round still needs from the mail (more than `take` when converting,
--           because only what fits now is taken)
-- A round of c crafts fits when simulating it from the bags as they are now (what is in them, plus what the
-- mail and vendor add, then every craft the materials allow) never needs more slots than the batch's items
-- take now plus the free slots (minus what the batch's other recipes still need, and one slot of slack).
function Batch.NextRound(b)
  local done = FinalCraft(b).done
  local remaining = b.plannedCrafts - done
  if remaining <= 0 then
    return 0, {}, false, {}
  end
  local plan = Batch.Plan(b)
  local free = ns.Bags.FreeSlots() - Batch.ReservedByOthers(b)
  local convert = Batch.ConvertMode(b)
  local spare = ns.Bags.SLACK + (convert and 1 or 0) -- converting keeps a slot for the first intermediate

  local function Fits(c)
    local input = RoundInput(b, plan, done + c)
    -- Converting at the mailbox, the raw materials only pass through: count from when the intermediates
    -- are made.
    input.afterIntermediates = convert
    local peak, startSlots = ns.Bags.Simulate(plan, input)
    return peak - startSlots + spare <= free
  end
  -- More crafts never need fewer slots, so search for the largest that fits.
  local low, high = 0, remaining
  while low < high do
    local mid = math.ceil((low + high) / 2)
    if Fits(mid) then
      low = mid
    else
      high = mid - 1
    end
  end
  local crafts = low

  -- What the mail still has to give for `c` crafts this round: enough for every craft made so far plus
  -- c more, minus what has been collected (in the bags or already used by crafting).
  local function TakeFor(c)
    local take = {}
    for _, entry in ipairs(b.ah) do
      local stillInMail = entry.units - Batch.MailCount(b, entry)
      local total = math.ceil((done + c) * entry.units / b.plannedCrafts - 1e-6)
      take[entry.itemID] = math.max(0, math.min(stillInMail, total - Batch.MailCount(b, entry)))
    end
    return take
  end

  local wanted = TakeFor(crafts)
  if not convert then
    return crafts, wanted, false, wanted
  end
  -- Converting: take only what fits in the free slots now (one stays free for the first intermediate).
  local fitsNow = free - 1
  local low2, high2 = 0, crafts
  while low2 < high2 do
    local mid = math.ceil((low2 + high2) / 2)
    if ns.Bags.SlotsFor(TakeFor(mid)) <= fitsNow then
      low2 = mid
    else
      high2 = mid - 1
    end
  end
  return crafts, TakeFor(low2), true, wanted
end

-- The first step not yet done, or nil when all are.
function Batch.CurrentStep(b)
  for _, step in ipairs(Batch.STEPS) do
    if not b.done[step] then
      return step
    end
  end
end

local function AllDone(list, isDone)
  for _, entry in ipairs(list) do
    if not isDone(entry) then
      return false
    end
  end
  return true
end

-- The open profession window belongs to this craft's profession and isn't someone else's.
function Batch.ProfessionOpen(craft)
  if not (ProfessionsFrame and ProfessionsFrame:IsShown()) then
    return false
  end
  local info = C_TradeSkillUI.GetBaseProfessionInfo()
  if not info or info.professionID ~= craft.professionID then
    return false
  end
  if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then
    return false
  end
  return true
end

local function StationReady(b)
  local final = FinalCraft(b)
  if not Batch.ProfessionOpen(final) or not C_TradeSkillUI.GetRecipeRequirements then
    return false
  end
  local ok, requirements = pcall(C_TradeSkillUI.GetRecipeRequirements, final.recipeID)
  if not ok or type(requirements) ~= "table" then
    return false
  end
  for _, requirement in ipairs(requirements) do
    if not requirement.met then
      return false
    end
  end
  return true
end

-- Ticks off every step whose condition is now met, in one batch. Ticked steps stay ticked.
local function UpdateOne(b)
  local done = b.done
  if not done.buy and AllDone(b.ah, function(e) return e.bought >= e.units end) then
    done.buy = true
  end
  if done.buy and not done.mail and AllDone(b.ah, function(e) return Batch.MailCount(b, e) >= e.units end) then
    done.mail = true
  end
  if not done.vendor and AllDone(b.vendor, function(e) return e.bought >= e.units end) then
    done.vendor = true
  end
  if not done.station and (StationReady(b) or FinalCraft(b).done > 0) then
    done.station = true
  end
  if not done.craft and AllDone(b.crafts, function(e) return e.done >= e.count end) then
    done.craft = true
  end
  -- Selling is done once crafting is and nothing from the batch is left in the bags to sell (crafted items
  -- the player equipped, banked or used are theirs to keep).
  if done.craft and not done.sell and b.sold > 0 and Batch.Sellable(b) == 0 then
    done.sell = true
  end
end

-- Ticks off steps in every open batch.
function Batch.Update()
  for _, b in ipairs(Batch.All()) do
    UpdateOne(b)
  end
  Changed()
end

-- A step is done when it is done for every recipe in the batch.
function Batch.StepDone(step)
  for _, b in ipairs(Batch.All()) do
    if not b.done[step] then
      return false
    end
  end
  return true
end

-- The first step not yet done for every recipe, or nil when all are.
function Batch.CurrentStepAll()
  for _, step in ipairs(Batch.STEPS) do
    if not Batch.StepDone(step) then
      return step
    end
  end
end

-- Ticking a step by hand ticks (or unticks) it for every recipe.
function Batch.Toggle(step)
  local value = not Batch.StepDone(step)
  local list = {}
  for i, b in ipairs(Batch.All()) do
    list[i] = b
  end
  for _, b in ipairs(list) do
    -- Ticking the buy step means buying is over: keep only what was actually bought.
    if step == "buy" and value then
      Batch.FitToPurchases(b)
    end
    b.done[step] = value
  end
  Changed()
end

-- Closes the batch, logging what each recipe in it spent and earned.
function Batch.Finish()
  local all = Batch.All()
  for _, b in ipairs(all) do
    table.insert(ns.charDB.batchLog, {
      name = b.name, created = b.created, finished = time(),
      crafts = FinalCraft(b).done, sold = b.sold,
      spentAH = b.spentAH, spentVendor = b.spentVendor, revenue = b.revenue, estimate = b.estimate,
    })
    ns.Products.Record(b.name, FinalCraft(b).done, b.sold, b.revenue, b.spentAH + b.spentVendor)
  end
  wipe(all)
  Changed()
  ns.Summary.Refresh()
end

-- The batch's totals across its recipes: spentAH, spentVendor, revenue, estimate.
function Batch.Totals()
  local totals = { spentAH = 0, spentVendor = 0, revenue = 0, estimate = 0 }
  for _, b in ipairs(Batch.All()) do
    totals.spentAH = totals.spentAH + b.spentAH
    totals.spentVendor = totals.spentVendor + b.spentVendor
    totals.revenue = totals.revenue + b.revenue
    totals.estimate = totals.estimate + (b.estimate or 0)
  end
  return totals
end

-- Actions (each from a button click, for the batch shown) -------------------------------------------------

-- Takes the batch's AH purchases from the mail: everything, or (working in rounds) only as much as fits.
function Batch.CollectMail(b)
  if ns.db.useRounds and b.perCraft then
    local crafts, take, convert = Batch.NextRound(b)
    if crafts == 0 then
      ns.Print("not enough bag space for even one craft's materials. Sell or free up some slots first.")
      return
    end
    if convert then
      ns.Print(("collecting what fits now. Make %s here, then Collect again."):format(b.crafts[1].name))
    else
      ns.Print(("collecting enough for %d crafts (what fits in your bags)."):format(crafts))
    end
    ns.Mail.Collect(take)
  else
    ns.Mail.Collect(Batch.MailItems(b))
  end
end

-- { [itemID] = true } for every AH material of the batch.
function Batch.MailItems(b)
  local items = {}
  for _, entry in ipairs(b.ah) do
    items[entry.itemID] = true
  end
  return items
end

local buyingFor, sellingFor -- the batch whose Buy / Sell button started the merchant run

function Batch.BuyFromVendor(b)
  local orders = {}
  for _, entry in ipairs(b.vendor) do
    orders[#orders + 1] = { itemID = entry.itemID, quantity = Batch.VendorTarget(b, entry) - entry.bought }
  end
  buyingFor = b
  ns.Merchant.Buy(orders)
end

function Batch.Sell(b)
  sellingFor = b
  ns.Merchant.Sell(b.outputItemID, Batch.Sellable(b))
end

-- How many of a craft the materials in the bags allow, counted from the batch's own list of what the
-- craft uses (the game's numAvailable reads 0 on Forever even with the materials in the bags).
function Batch.MaterialsFor(craft)
  if craft.reagents and #craft.reagents > 0 then
    local most = math.huge
    for _, reagent in ipairs(craft.reagents) do
      most = math.min(most, math.floor(Count(reagent.itemID) / reagent.quantity))
    end
    return most
  end
  -- Batches started before the reagent list was saved: fall back to the game's count.
  local info = C_TradeSkillUI.GetRecipeInfo(craft.recipeID)
  return info and info.numAvailable or 0
end

-- How many of a craft can be started now (the profession window must be open).
function Batch.CraftableNow(craft)
  if not Batch.ProfessionOpen(craft) then
    return 0
  end
  return math.max(0, math.min(craft.count - craft.done, Batch.MaterialsFor(craft)))
end

-- /cv debug: what the batch knows about each craft, to compare with what the game says.
function Batch.Debug()
  if not Batch.IsOpen() then
    ns.Print("no batch open.")
    return
  end
  local open = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
  ns.Print(("profession window: %s (id %s), shown %s"):format(tostring(open and open.professionName),
    tostring(open and open.professionID), tostring(ProfessionsFrame and ProfessionsFrame:IsShown())))
  for _, b in ipairs(Batch.All()) do
    for _, craft in ipairs(b.crafts) do
      local info = C_TradeSkillUI.GetRecipeInfo(craft.recipeID)
      ns.Print(("%s: recipe %d, profession %s, done %d/%d, from bags %d, game numAvailable %s, crafting %s"):format(
        craft.name, craft.recipeID, tostring(craft.professionID), craft.done, craft.count, Batch.MaterialsFor(craft),
        tostring(info and info.numAvailable), tostring(Batch.IsCrafting(craft))))
      for _, reagent in ipairs(craft.reagents or {}) do
        ns.Print(("   uses %d x %s, in bags %d"):format(reagent.quantity, ns.ItemName(reagent.itemID) or reagent.itemID,
          Count(reagent.itemID)))
      end
    end
  end
end

local lastCrafted, craftingFor -- recipe and batch of the last Craft click (to recognise the game's repeats)
local runLeft = 0 -- crafts still to finish in the run the last Start crafting click began

-- Crafting stopped, for any reason (done, bags full, out of materials, moved or Esc): the auction house bell
-- (on the Master channel, so it plays even with sound effects off) and a taskbar flash, so the player can
-- look away, or work across the room, while it crafts.
local AUCTION_BELL_SOUND = 5274 -- the auction house's opening bell
local STOP_CHECK_DELAY = 2 -- seconds with no new cast before crafting counts as stopped (repeats follow at once)
local activeSpell -- the batch craft being crafted, from its first cast until crafting stops
local stopCheck = 0 -- bumped by every new cast, so an older pending check knows it is stale

local function CraftNamed(spellID)
  for _, b in ipairs(Batch.All()) do
    for _, craft in ipairs(b.crafts) do
      if craft.recipeID == spellID then
        return craft
      end
    end
  end
end

local function CraftingStopped(spellID)
  local craft = CraftNamed(spellID)
  local name = craft and craft.name or "your batch"
  if lastCrafted == spellID and runLeft == 0 then
    ns.Print(("finished crafting %s."):format(name))
  elseif ns.Bags.FreeSlots() == 0 then
    ns.Print(("crafting %s stopped: your bags are full. Sell or free up some slots, then Start crafting again.")
      :format(name))
  else
    ns.Print(("crafting %s stopped."):format(name))
  end
  if lastCrafted == spellID then
    runLeft = 0
  end
  if ns.db.craftSound then
    PlaySound(SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN or AUCTION_BELL_SOUND, "Master")
    if FlashClientIcon then
      FlashClientIcon()
    end
  end
end

local function IsCasting(spellID)
  local casting = select(9, UnitCastingInfo("player"))
  return casting ~= nil and not ns.AnySecret(casting) and casting == spellID
end

-- A batch craft's cast started: crafting is under way (and any pending stop check is stale).
ns.On("UNIT_SPELLCAST_START", function(_, unit, _, spellID)
  if ns.AnySecret(unit, spellID) or unit ~= "player" then
    return
  end
  if spellID == lastCrafted or CraftNamed(spellID) then
    activeSpell = spellID
    stopCheck = stopCheck + 1
  end
end)

-- A cast ended (made, failed, interrupted): if no new cast starts soon, crafting has stopped.
local function OnCastEnded(_, unit, _, spellID)
  if ns.AnySecret(unit, spellID) or unit ~= "player" or not activeSpell or spellID ~= activeSpell then
    return
  end
  stopCheck = stopCheck + 1
  local token = stopCheck
  C_Timer.After(STOP_CHECK_DELAY, function()
    if token == stopCheck and activeSpell == spellID and not IsCasting(spellID) then
      activeSpell = nil
      CraftingStopped(spellID)
    end
  end)
end
ns.On("UNIT_SPELLCAST_STOP", OnCastEnded)
ns.On("UNIT_SPELLCAST_FAILED", OnCastEnded)
ns.On("UNIT_SPELLCAST_INTERRUPTED", OnCastEnded)
ns.On("UNIT_SPELLCAST_SUCCEEDED", OnCastEnded)

-- True while the player is crafting this recipe: casting it now, or the game is repeating it (there is a
-- short gap between casts). Its materials are then spoken for, so CraftableNow can read 0.
function Batch.IsCrafting(craft)
  local spellID = select(9, UnitCastingInfo("player"))
  if spellID and not ns.AnySecret(spellID) and spellID == craft.recipeID then
    return true
  end
  local repeating = C_TradeSkillUI.IsRecipeRepeating and C_TradeSkillUI.IsRecipeRepeating()
  return repeating and not ns.AnySecret(repeating) and lastCrafted == craft.recipeID and craft.done < craft.count or false
end

function Batch.Craft(b, index)
  local craft = b and b.crafts[index]
  local count = craft and Batch.CraftableNow(craft) or 0
  if count > 0 then
    lastCrafted, craftingFor = craft.recipeID, b
    runLeft = count
    C_TradeSkillUI.CraftRecipe(craft.recipeID, count)
  end
end

-- Shows a recipe in the open profession window. The new window's recipe list selects and scrolls by itself
-- (a plain call; C_TradeSkillUI.OpenRecipe is blocked for addons in some cases on Forever).
local function SelectRecipe(recipeID)
  local page = ProfessionsFrame and ProfessionsFrame:IsShown() and ProfessionsFrame.CraftingPage
  local list = page and page.RecipeList
  local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
  if list and type(list.SelectRecipe) == "function" and info then
    pcall(list.SelectRecipe, list, info, true)
  end
end

local selectWhenOpen -- recipe to show once the profession window has opened

-- Opens the profession a craft needs (from a button click) and shows its recipe.
function Batch.OpenProfession(b, index)
  local craft = b and b.crafts[index]
  if not craft then
    return
  end
  if Batch.ProfessionOpen(craft) then
    SelectRecipe(craft.recipeID)
    return
  end
  selectWhenOpen = craft.recipeID
  local ok, opened = false, nil
  if craft.professionID and C_TradeSkillUI.OpenTradeSkill then
    ok, opened = pcall(C_TradeSkillUI.OpenTradeSkill, craft.professionID)
  end
  if not ok or opened == false then
    selectWhenOpen = nil
    ns.Print(("couldn't open %s. Open it from your spellbook or action bar."):format(craft.professionName or "the profession"))
  end
end

ns.On("TRADE_SKILL_LIST_UPDATE", function()
  if selectWhenOpen then
    local recipeID = selectWhenOpen
    selectWhenOpen = nil
    C_Timer.After(0.2, function()
      SelectRecipe(recipeID)
    end)
  end
end)

-- Tracking ----------------------------------------------------------------------------------------------
-- Each event is credited to one batch: the one whose button (or shopping list) caused it, or else the
-- first open batch that still needs that item.

local function IsOpen(b)
  for _, open in ipairs(Batch.All()) do
    if open == b then
      return true
    end
  end
  return false
end

local function FirstNeeding(test)
  for _, b in ipairs(Batch.All()) do
    if test(b) then
      return b
    end
  end
end

-- Called by Shopping.lua for every commodity purchase that went through. `target` is the batch of the
-- shopping list it was bought from, if any.
function Batch.OnAHPurchase(itemID, quantity, cost, target)
  local function Needs(b)
    if b.done.buy then
      return false
    end
    for _, entry in ipairs(b.ah) do
      if entry.itemID == itemID and entry.bought < entry.units then
        return true
      end
    end
    return false
  end
  local b = (target and IsOpen(target) and target) or FirstNeeding(Needs)
  if not b then
    return
  end
  for _, entry in ipairs(b.ah) do
    if entry.itemID == itemID then
      entry.bought = entry.bought + quantity
      b.spentAH = b.spentAH + (cost or 0)
      ns.Session.AddAH(itemID, quantity, cost)
      break
    end
  end
  Batch.Update()
end

-- Vendor buying and selling are read from the bags and gold while a merchant is open, not from the Buy and
-- Sell buttons, so buying or selling by hand (right-click, dragging to the merchant) counts the same way.
-- A crafted item leaving the bags while gold goes up is a sale; a vendor material arriving while gold goes
-- down is a purchase. Counts that change without gold (crafting at the vendor, equipping a crafted bag) are
-- not. Each is credited at the known price, never for more units than the gold change pays for.
local merchantSnap -- { money, counts = { [itemID] = units in bags } } while a merchant is open
local reconcilePending, merchantToken = false, 0

local function TrackedItems()
  local items = {}
  for _, b in ipairs(Batch.All()) do
    items[b.outputItemID] = true
    for _, entry in ipairs(b.vendor) do
      items[entry.itemID] = true
    end
  end
  return items
end

local function TakeSnapshot()
  merchantSnap = { money = GetMoney(), counts = {} }
  for itemID in pairs(TrackedItems()) do
    merchantSnap.counts[itemID] = ns.Bags.CountInBags(itemID)
  end
end

local function CreditSale(itemID, units, gained)
  local function Sells(b)
    return b.outputItemID == itemID and b.sold < Batch.SellTarget(b)
  end
  local function Makes(b)
    return b.outputItemID == itemID
  end
  local b = (sellingFor and IsOpen(sellingFor) and Sells(sellingFor) and sellingFor) or FirstNeeding(Sells)
    or FirstNeeding(Makes)
  if not b or not b.sellPrice or b.sellPrice <= 0 then
    return gained
  end
  local n = math.min(units, math.floor(gained / b.sellPrice + 1e-6))
  if n > 0 then
    local revenue = n * b.sellPrice
    b.sold = b.sold + n
    b.revenue = b.revenue + revenue
    ns.Session.AddSale(itemID, n, revenue)
    gained = gained - revenue
  end
  return gained
end

local function CreditPurchase(itemID, units, paid)
  local function Wants(b)
    for _, entry in ipairs(b.vendor) do
      if entry.itemID == itemID and entry.bought < entry.units then
        return entry
      end
    end
  end
  local function Has(b)
    for _, entry in ipairs(b.vendor) do
      if entry.itemID == itemID then
        return entry
      end
    end
  end
  local b = (buyingFor and IsOpen(buyingFor) and Has(buyingFor) and buyingFor) or FirstNeeding(Wants) or FirstNeeding(Has)
  local entry = b and Has(b)
  if not entry or not entry.price or entry.price <= 0 then
    return paid
  end
  local n = math.min(units, math.floor(paid / entry.price + 1e-6))
  if n > 0 then
    local cost = math.min(paid, math.floor(n * entry.price + 0.5))
    entry.bought = entry.bought + n
    b.spentVendor = b.spentVendor + cost
    ns.Session.AddVendor(itemID, n, cost)
    paid = paid - cost
  end
  return paid
end

local function Reconcile()
  if not merchantSnap then
    return
  end
  local before = merchantSnap
  local change = GetMoney() - before.money
  local items = TrackedItems()
  local outputs = {}
  for _, b in ipairs(Batch.All()) do
    outputs[b.outputItemID] = true
  end
  for itemID in pairs(items) do
    local was = before.counts[itemID]
    if was then
      local now = ns.Bags.CountInBags(itemID)
      if outputs[itemID] and now < was and change > 0 then
        change = CreditSale(itemID, was - now, change)
      elseif not outputs[itemID] and now > was and change < 0 then
        change = -CreditPurchase(itemID, now - was, -change)
      end
    end
  end
  TakeSnapshot()
  Batch.Update()
end

-- Bag and gold updates arrive a moment apart; reconcile once both have settled.
local function ScheduleReconcile()
  if not merchantSnap or reconcilePending then
    return
  end
  reconcilePending = true
  C_Timer.After(0.4, function()
    reconcilePending = false
    Reconcile()
  end)
end

ns.On("MERCHANT_SHOW", function()
  merchantToken = merchantToken + 1
  TakeSnapshot()
end)
ns.On("BAG_UPDATE_DELAYED", ScheduleReconcile)
ns.On("PLAYER_MONEY", ScheduleReconcile)
ns.On("MERCHANT_CLOSED", function()
  -- The last sale's updates can arrive just after the window closes.
  local token = merchantToken
  C_Timer.After(0.5, function()
    if token == merchantToken then
      Reconcile()
      merchantSnap = nil
    end
  end)
end)

-- One finished craft. In retail-based clients a recipe ID is the ID of the spell that crafts it.
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if ns.AnySecret(unit, spellID) or unit ~= "player" then
    return
  end
  local function Crafting(b)
    for _, craft in ipairs(b.crafts) do
      if craft.recipeID == spellID and craft.done < craft.count then
        return craft
      end
    end
  end
  local b = (craftingFor and IsOpen(craftingFor) and Crafting(craftingFor) and craftingFor) or FirstNeeding(Crafting)
  local craft = b and Crafting(b)
  if craft then
    craft.done = craft.done + 1
    ns.Session.AddCraft(craft.name)
    Batch.Update()
  end
  -- Count down the run the last Start crafting click began (also when the batch's count was already reached).
  -- (The bell when crafting stops is rung by the cast tracking above.)
  if spellID == lastCrafted and runLeft > 0 then
    runLeft = runLeft - 1
  end
end)

-- How many items a craft really made (some make more than one).
ns.On("TRADE_SKILL_ITEM_CRAFTED_RESULT", function(_, data)
  if type(data) ~= "table" or ns.AnySecret(data.itemID, data.quantity) or not tonumber(data.quantity) then
    return
  end
  local function Makes(b)
    return b.outputItemID == data.itemID
  end
  local b = (craftingFor and IsOpen(craftingFor) and Makes(craftingFor) and craftingFor) or FirstNeeding(Makes)
  if b then
    b.made = b.made + tonumber(data.quantity)
  end
end)

local function UpdateIfOpen()
  if #Batch.All() > 0 then
    Batch.Update()
  end
end

ns.On("BAG_UPDATE_DELAYED", UpdateIfOpen)
ns.On("TRADE_SKILL_SHOW", UpdateIfOpen)
ns.On("TRADE_SKILL_LIST_UPDATE", UpdateIfOpen)
ns.On("TRADE_SKILL_CLOSE", UpdateIfOpen)
