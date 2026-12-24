-- Calc.lua: pure profit maths for Crafty Vendor (see docs/spec.md, "Calculation").
-- No WoW API calls here, so this file also runs under plain Lua for tests/test_calc.lua.
-- All money values are in copper.

local _, ns = ...
ns = ns or {}

local Calc = {}
ns.Calc = Calc

-- Safety limit on crafts per recipe, used when the user sets no maximum.
-- Only matters for materials with unlimited supply (manual price overrides).
Calc.MAX_CRAFTS = 5000

-- How many levels of intermediate crafting to consider (e.g. bag <- bolt <- cloth is 1 level).
Calc.MAX_DEPTH = 3

--[[ A problem describes one recipe and everywhere its materials can come from:

problem = {
  revenuePerCraft = <copper>,  -- vendor value of all outputs of one craft
  recipe = <craft>,            -- the recipe itself
  sources = {
    [itemID] = {
      listings = { { price = <per unit>, quantity = n }, ... },  -- AH listings, cheapest first (optional)
      craft = <craft>,                                            -- a known recipe that makes this item (optional)
    },
  },
}
craft = {
  outputQuantity = n,                                         -- items made per craft (intermediates only)
  materials = { { itemID = n, quantity = n }, ... },          -- bought on the AH or crafted
  vendorMats = { { itemID = n, quantity = n, price = <per unit> }, ... },
}

Each unit of a material comes from leftover crafted stock, the cheapest AH listing, or crafting it, whichever
is cheapest per unit right now. Listings are shared, so crafting an intermediate and buying the same item
directly draw from the same listings. ]]

-- Purchase state. Copied before pricing each craft so a craft that isn't worth it can be thrown away.
local function NewState()
  return { cursor = {}, stock = {}, ah = {}, vendor = {}, crafted = {}, spent = 0 }
end

local function CopyMap(map, deep)
  local copy = {}
  for key, value in pairs(map) do
    if deep then
      local inner = {}
      for k, v in pairs(value) do
        inner[k] = v
      end
      copy[key] = inner
    else
      copy[key] = value
    end
  end
  return copy
end

local function Copy(st)
  return {
    cursor = CopyMap(st.cursor, true),
    stock = CopyMap(st.stock),
    ah = CopyMap(st.ah, true),
    vendor = CopyMap(st.vendor, true),
    crafted = CopyMap(st.crafted),
    spent = st.spent,
  }
end

-- Price of the next unit from an item's AH listings, without buying it. nil if none are left.
local function PeekListing(source, st, itemID)
  local listings = source and source.listings
  if not listings then
    return nil
  end
  local cursor = st.cursor[itemID] or { index = 1, used = 0 }
  local index, used = cursor.index, cursor.used
  while listings[index] and used >= listings[index].quantity do
    index, used = index + 1, 0
  end
  return listings[index] and listings[index].price
end

local function TakeListing(source, st, itemID, price)
  local cursor = st.cursor[itemID]
  if not cursor then
    cursor = { index = 1, used = 0 }
    st.cursor[itemID] = cursor
  end
  while cursor.used >= source.listings[cursor.index].quantity do
    cursor.index, cursor.used = cursor.index + 1, 0
  end
  cursor.used = cursor.used + 1
  local bought = st.ah[itemID]
  if not bought then
    bought = { units = 0, cost = 0 }
    st.ah[itemID] = bought
  end
  bought.units = bought.units + 1
  bought.cost = bought.cost + price
  st.spent = st.spent + price
end

local CraftOnce

-- Gets one unit of an item into state st. Returns what it cost now, or nil if it can't be had.
local function AcquireUnit(problem, st, itemID, depth)
  if (st.stock[itemID] or 0) > 0 then
    st.stock[itemID] = st.stock[itemID] - 1
    return 0 -- left over from an earlier craft, already paid for
  end
  local source = problem.sources[itemID]
  local price = PeekListing(source, st, itemID)

  if source and source.craft and depth < Calc.MAX_DEPTH then
    local trial = Copy(st)
    local batchCost = CraftOnce(problem, trial, source.craft, depth + 1, itemID)
    if batchCost and (not price or batchCost / source.craft.outputQuantity < price) then
      for key, value in pairs(trial) do
        st[key] = value
      end
      st.stock[itemID] = (st.stock[itemID] or 0) + source.craft.outputQuantity - 1
      return batchCost
    end
  end

  if not price then
    return nil
  end
  TakeListing(source, st, itemID, price)
  return price
end

-- Buys everything one craft needs into state st. Returns the cost, or nil if supply runs out.
-- itemID is the crafted item for intermediates (nil for the recipe itself).
CraftOnce = function(problem, st, craft, depth, itemID)
  local cost = 0
  for _, mat in ipairs(craft.vendorMats or {}) do
    local bought = st.vendor[mat.itemID]
    if not bought then
      bought = { units = 0, cost = 0, price = mat.price }
      st.vendor[mat.itemID] = bought
    end
    bought.units = bought.units + mat.quantity
    bought.cost = bought.cost + mat.quantity * mat.price
    cost = cost + mat.quantity * mat.price
    st.spent = st.spent + mat.quantity * mat.price
  end
  for _, mat in ipairs(craft.materials) do
    for _ = 1, mat.quantity do
      local unitCost = AcquireUnit(problem, st, mat.itemID, depth)
      if not unitCost then
        return nil
      end
      cost = cost + unitCost
    end
  end
  if itemID then
    st.crafted[itemID] = (st.crafted[itemID] or 0) + 1
  end
  return cost
end

local function ByCostDesc(a, b)
  if a.cost ~= b.cost then
    return a.cost > b.cost
  end
  return a.itemID < b.itemID
end

-- Finds the peak craft count for one recipe: adds crafts while the next one's profit is strictly above 0,
-- so break-even crafts are never included.
-- maxCrafts: optional craft limit. budget: optional copper the character can spend on materials.
-- Returns {
--   crafts, profit, profitPerCraft, spent,
--   limitedBySupply, limitedByGold, capped,
--   ah = { { itemID, units, cost, avgPrice } },      -- AH purchases, biggest cost first
--   vendor = { { itemID, units, cost, price } },     -- vendor purchases
--   intermediates = { { itemID, crafts } },          -- items to craft before the recipe itself
-- }
function Calc.FindPeak(problem, maxCrafts, budget)
  maxCrafts = maxCrafts or Calc.MAX_CRAFTS
  local st = NewState()
  local crafts, profit = 0, 0
  local limitedBySupply, limitedByGold, capped = false, false, false

  while true do
    if crafts >= maxCrafts then
      capped = true
      break
    end
    local trial = Copy(st)
    local cost = CraftOnce(problem, trial, problem.recipe, 0, nil)
    if not cost then
      limitedBySupply = true
      break
    end
    local marginal = problem.revenuePerCraft - cost
    if marginal <= 0 then
      break
    end
    if budget and trial.spent > budget then
      limitedByGold = true
      break
    end
    st = trial
    crafts = crafts + 1
    profit = profit + marginal
  end

  local result = {
    crafts = crafts,
    profit = profit,
    profitPerCraft = crafts > 0 and profit / crafts or 0,
    spent = st.spent,
    limitedBySupply = limitedBySupply,
    limitedByGold = limitedByGold,
    capped = capped,
    ah = {},
    vendor = {},
    intermediates = {},
  }
  for itemID, bought in pairs(st.ah) do
    table.insert(result.ah, { itemID = itemID, units = bought.units, cost = bought.cost,
      avgPrice = bought.cost / bought.units })
  end
  for itemID, bought in pairs(st.vendor) do
    table.insert(result.vendor, { itemID = itemID, units = bought.units, cost = bought.cost, price = bought.price })
  end
  for itemID, count in pairs(st.crafted) do
    table.insert(result.intermediates, { itemID = itemID, crafts = count, cost = 0 })
  end
  table.sort(result.ah, ByCostDesc)
  table.sort(result.vendor, ByCostDesc)
  table.sort(result.intermediates, ByCostDesc)
  return result
end

-- Like FindPeak, but some vendor items are only sold in bundles (e.g. spices in 5s). bundles[itemID] = size.
-- Lowers the craft count until every vendor item is bought in whole bundles, so nothing is left over.
-- Adds roundedForBundles = true when that lowered the count. Gives up after `tries` steps down (0 crafts).
function Calc.FindPeakWholeBundles(problem, maxCrafts, budget, bundles, tries)
  local function Whole(peak)
    for _, bought in ipairs(peak.vendor) do
      local size = bundles[bought.itemID]
      if size and size > 1 and bought.units % size ~= 0 then
        return false
      end
    end
    return true
  end

  local peak = Calc.FindPeak(problem, maxCrafts, budget)
  if Whole(peak) then
    return peak
  end
  local first = peak
  for _ = 1, tries or 100 do
    if peak.crafts == 0 then
      break
    end
    peak = Calc.FindPeak(problem, peak.crafts - 1, budget)
    if peak.crafts > 0 and Whole(peak) then
      peak.capped = false
      peak.limitedBySupply = first.limitedBySupply
      peak.limitedByGold = first.limitedByGold
      peak.roundedForBundles = true
      return peak
    end
  end
  peak = Calc.FindPeak(problem, 0, budget)
  peak.capped = false
  peak.roundedForBundles = true
  return peak
end

-- Parses money typed by the user. A bare number is copper ("416"); otherwise any of g/s/c ("1g 20s 5c").
-- Returns copper, 0 for empty text, or nil if the text can't be read.
function Calc.ParseMoney(text)
  text = (text or ""):lower():gsub("%s+", "")
  if text == "" then
    return 0
  end
  if text:match("^%d+$") then
    return tonumber(text)
  end
  local total, matched = 0, ""
  for amount, unit in text:gmatch("(%d+)([gsc])") do
    total = total + tonumber(amount) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
    matched = matched .. amount .. unit
  end
  if matched ~= text then
    return nil
  end
  return total
end

-- Formats copper as plain text the user can edit and ParseMoney can read back, e.g. "1g 20s 5c".
function Calc.FormatMoneyPlain(copper)
  copper = math.floor(copper or 0)
  local gold = math.floor(copper / 10000)
  local silver = math.floor(copper % 10000 / 100)
  local rest = copper % 100
  local parts = {}
  if gold > 0 then parts[#parts + 1] = gold .. "g" end
  if silver > 0 then parts[#parts + 1] = silver .. "s" end
  if rest > 0 or #parts == 0 then parts[#parts + 1] = rest .. "c" end
  return table.concat(parts, " ")
end

return Calc
