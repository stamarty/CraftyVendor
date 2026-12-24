-- Plain-Lua tests for Calc.lua. Run from the repo root:  lua tests/test_calc.lua
local Calc = dofile("Calc.lua")

local failures = 0
local function check(name, actual, expected)
  if actual ~= expected then
    failures = failures + 1
    print(("FAIL %s: expected %s, got %s"):format(name, tostring(expected), tostring(actual)))
  else
    print("ok   " .. name)
  end
end

local VENDOR_ITEM = 99

-- One AH material (item 1) and optionally one vendor material.
local function single(revenue, vendorCost, quantity, listings, maxCrafts, budget)
  local vendorMats = {}
  if vendorCost > 0 then
    vendorMats[1] = { itemID = VENDOR_ITEM, quantity = 1, price = vendorCost }
  end
  return Calc.FindPeak({
    revenuePerCraft = revenue,
    recipe = { materials = { { itemID = 1, quantity = quantity } }, vendorMats = vendorMats },
    sources = { [1] = { listings = listings } },
  }, maxCrafts, budget)
end

local function find(list, itemID)
  for _, entry in ipairs(list) do
    if entry.itemID == itemID then
      return entry
    end
  end
end

-- Acceptance criterion 1: tail listings from the screenshot, 250c revenue, 36c Hot Spice per craft.
local tails = {
  { price = 205, quantity = 24 },
  { price = 211, quantity = 8 },
  { price = 212, quantity = 71 },
  { price = 213, quantity = 34 },
  { price = 225, quantity = 1 },
  { price = 250, quantity = 10 },
  { price = 350, quantity = 18 },
}
local peak = single(250, 36, 1, tails)
check("AC1 peak crafts", peak.crafts, 137)
check("AC1 peak profit", peak.profit, 416)
check("AC1 tails bought", find(peak.ah, 1).units, 137)
check("AC1 tails cost", find(peak.ah, 1).cost, 137 * 214 - 416)
check("AC1 hot spice", find(peak.vendor, VENDOR_ITEM).cost, 137 * 36)
check("AC1 spent", peak.spent, 137 * 250 - 416)
check("AC1 not limited by supply", peak.limitedBySupply, false)

-- Acceptance criterion 2: the recipe is hidden at a 500c minimum (the flyout compares profit to the minimum).
check("AC2 below 500c minimum", peak.profit < 500, true)

-- Acceptance criterion 3: break-even listings are never bought.
local breakEven = single(100, 0, 1, { { price = 90, quantity = 2 }, { price = 100, quantity = 5 } })
check("AC3 break-even excluded", breakEven.crafts, 2)
check("AC3 profit", breakEven.profit, 20)

-- Listing exhaustion caps the peak and flags it.
local short = single(100, 0, 2, { { price = 10, quantity = 5 } })
check("supply cap crafts", short.crafts, 2)
check("supply cap flag", short.limitedBySupply, true)

-- A craft that needs units from two listings.
local split = single(100, 0, 3, { { price = 10, quantity = 4 }, { price = 20, quantity = 10 } })
check("split listing crafts", split.crafts, 4) -- 30c, 50c, 60c, 60c per craft, all under 100c
check("split listing cost", find(split.ah, 1).cost, 4 * 10 + 8 * 20)

-- No profitable craft at all.
check("unprofitable recipe", single(50, 0, 1, { { price = 60, quantity = 5 } }).crafts, 0)

-- Two AH materials: the peak stops when their combined marginal cost reaches the margin.
local two = Calc.FindPeak({
  revenuePerCraft = 100,
  recipe = {
    materials = { { itemID = 1, quantity = 1 }, { itemID = 2, quantity = 2 } },
    vendorMats = { { itemID = VENDOR_ITEM, quantity = 1, price = 10 } },
  },
  sources = {
    [1] = { listings = { { price = 30, quantity = 3 }, { price = 70, quantity = 9 } } },
    [2] = { listings = { { price = 10, quantity = 100 } } },
  },
})
check("two materials crafts", two.crafts, 3)
check("two materials profit", two.profit, 3 * (90 - 30 - 20))

-- Unlimited supply (manual price override) stops at the craft limit.
local unlimited = single(100, 0, 1, { { price = 50, quantity = math.huge } }, 25)
check("craft limit crafts", unlimited.crafts, 25)
check("craft limit flag", unlimited.capped, true)
check("default limit", single(100, 0, 1, { { price = 50, quantity = math.huge } }).crafts, Calc.MAX_CRAFTS)

-- Gold limit: AC1 with 1000c to spend. Each of the first crafts costs 205c + 36c = 241c, so 4 fit.
local poor = single(250, 36, 1, tails, nil, 1000)
check("gold limit crafts", poor.crafts, 4)
check("gold limit flag", poor.limitedByGold, true)
check("gold limit spent", poor.spent, 4 * 241)

-- Crafting an intermediate: a bag needs 3 bolts and 3 vendor thread (10c). A bolt is 52c on the AH or
-- 2 cloth (16c each) to craft. Crafting wins while cloth lasts; then bolts come from the AH.
local function bagProblem(clothListings)
  return {
    revenuePerCraft = 300,
    recipe = {
      materials = { { itemID = 2, quantity = 3 } },
      vendorMats = { { itemID = VENDOR_ITEM, quantity = 3, price = 10 } },
    },
    sources = {
      [2] = {
        listings = { { price = 52, quantity = 20 } },
        craft = { outputQuantity = 1, materials = { { itemID = 3, quantity = 2 } }, vendorMats = {} },
      },
      [3] = { listings = clothListings },
    },
  }
end
local bag = Calc.FindPeak(bagProblem({ { price = 16, quantity = 100 } }))
check("intermediate crafts", bag.crafts, 23) -- 50 crafted + 20 bought = 70 bolts, 69 used
check("intermediate limited", bag.limitedBySupply, true)
check("intermediate bolts crafted", find(bag.intermediates, 2).crafts, 50)
check("intermediate cloth bought", find(bag.ah, 3).units, 100)
check("intermediate bolts bought", find(bag.ah, 2).units, 19)
check("intermediate profit", bag.profit, 23 * 300 - (100 * 16 + 19 * 52 + 23 * 30))

-- When crafting is dearer (cloth at 30c makes a 60c bolt), the cheaper AH bolts go first and crafting
-- only fills in once they run out (still profitable at 3 x 60c + 30c = 210c a bag).
local dear = Calc.FindPeak(bagProblem({ { price = 30, quantity = 100 } }))
check("dear: all AH bolts bought", find(dear.ah, 2).units, 20)
check("dear: rest crafted", find(dear.intermediates, 2).crafts, 49)
check("dear: crafts", dear.crafts, 23)

-- Vendor bundles: Hot Spice sold in 5s rounds AC1's 137 crafts down to 135, dropping two 1c-profit crafts.
local bundleProblem = {
  revenuePerCraft = 250,
  recipe = { materials = { { itemID = 1, quantity = 1 } },
    vendorMats = { { itemID = VENDOR_ITEM, quantity = 1, price = 36 } } },
  sources = { [1] = { listings = tails } },
}
local whole = Calc.FindPeakWholeBundles(bundleProblem, nil, nil, { [VENDOR_ITEM] = 5 })
check("bundles crafts", whole.crafts, 135)
check("bundles profit", whole.profit, 414)
check("bundles flag", whole.roundedForBundles, true)
check("bundles units", find(whole.vendor, VENDOR_ITEM).units, 135)
local already = Calc.FindPeakWholeBundles(bundleProblem, nil, nil, { [VENDOR_ITEM] = 1 })
check("bundle of 1 unchanged", already.crafts, 137)
check("bundle of 1 not flagged", already.roundedForBundles, nil)
local tooFew = Calc.FindPeakWholeBundles(bundleProblem, 3, nil, { [VENDOR_ITEM] = 5 })
check("fewer crafts than a bundle", tooFew.crafts, 0)

-- Money parsing and formatting.
check("parse copper", Calc.ParseMoney("416"), 416)
check("parse gsc", Calc.ParseMoney("1g 20s 5c"), 12005)
check("parse silver", Calc.ParseMoney("5S"), 500)
check("parse empty", Calc.ParseMoney(""), 0)
check("parse junk", Calc.ParseMoney("5 gold"), nil)
check("format", Calc.FormatMoneyPlain(12005), "1g 20s 5c")
check("format zero", Calc.FormatMoneyPlain(0), "0c")
check("format silver", Calc.FormatMoneyPlain(500), "5s")

if failures > 0 then
  print(failures .. " test(s) failed")
  os.exit(1)
end
print("All tests passed")
