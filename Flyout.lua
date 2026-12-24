-- Flyout.lua: the panel on the right edge of the auction house window.
-- It opens from a tab on the AH's shared side tab bar (AuctionHouseFrameTabSideBar), the same bar
-- AllTheThings uses. The outer frame is styled like ATT's windows; the recipe table inside is styled like
-- Auctionator's Shopping tab. Nothing is calculated until the panel is open.

local _, ns = ...
local Calc = ns.Calc

local Flyout = {}
ns.Flyout = Flyout

local PANEL_WIDTH = 410
local ROW_WIDTH = PANEL_WIDTH - 52
local ROW_HEIGHT = 22
local ICON = "Interface\\Icons\\INV_Misc_Coin_01"
local GREEN = "|cff40ff40"
local RED = "|cffff5050"
local GREY = "|cffa0a0a0"
local BEST = "|cff4da6ff" -- a recipe several characters know: the character it earns most on

-- Recipe table columns: { header, left edge, width, justify }. Row values use the same columns.
local COLUMNS = {
  { "Recipe", 0, 168, "LEFT" },
  { "Crafts", 168, 50, "RIGHT" },
  { "Profit", 218, 82, "RIGHT" },
  { "Each", 300, ROW_WIDTH - 300, "RIGHT" },
}
-- Detail lines: item name, quantity, unit price, total.
local DETAIL_COLUMNS = {
  { 16, 166, "LEFT" },
  { 182, 44, "RIGHT" },
  { 226, 62, "RIGHT" },
  { 288, ROW_WIDTH - 292, "RIGHT" },
}

local panel, tab, tabIndex, content, statusText, emptyText, footer, goldText
local rows = {}       -- pooled row buttons
local results = {}    -- profitable recipes from the last refresh, best first
local hidden = {}     -- { name, reason, red } for recipes not shown
local expandedKey     -- row key (see Evaluate) of the recipe whose details are open
local openGroups = {} -- [character key] = true for other characters' groups the player has expanded
local display = {}    -- what Layout shows: character headers and recipe rows, in order
local buyingID        -- recipe whose materials are being searched before its shopping list is made
local refreshPending = false
local waitingForItems = false -- some item data wasn't cached yet; refresh when it arrives

-- Helpers ------------------------------------------------------------------------------------------

local Money, UnitMoney = ns.Money, ns.UnitMoney

local function ItemName(itemID)
  local name = ns.ItemName(itemID)
  if not name then
    waitingForItems = true
    return "item " .. itemID
  end
  return name
end

local function SellPrice(itemID)
  local sellPrice = select(11, C_Item.GetItemInfo(itemID))
  if sellPrice == nil then
    waitingForItems = true
  end
  return sellPrice
end

-- Vendor buy price per item as seen at a merchant (by us, or else by Auctionator), or nil if no vendor
-- sells it as far as either knows.
local function VendorPrice(itemID)
  local known = ns.Merchant.Known(itemID)
  if known then
    return known
  end
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if api and api.GetVendorPriceByItemID then
    local price = api.GetVendorPriceByItemID(ns.CALLER_ID, itemID)
    if price and price > 0 then
      return price
    end
  end
end

-- The gold limit: this character's gold. Other characters' recipes have none (gold can be moved between
-- characters, and the limit only guards what this character puts on a shopping list).
local function Budget(owner)
  if ns.db.useGold and not owner then
    return GetMoney()
  end
end

-- Problem building ---------------------------------------------------------------------------------

-- Known recipes by the item they make, so materials a character can craft can be crafted instead of bought.
-- Only recipes of the same character (owner; nil for this one) count: an alt can't make this one's bolts.
local function RecipesByOutput(known, owner)
  local byOutput = {}
  if not ns.db.craftIntermediates then
    return byOutput
  end
  for _, entry in ipairs(known) do
    local output = entry.recipe.outputItemID
    if entry.owner == owner and output and not byOutput[output] then
      byOutput[output] = entry
    end
  end
  return byOutput
end

-- Returns a function owner -> RecipesByOutput(known, owner), worked out once per character.
local function ByOutputCache(known)
  local cache = {}
  return function(owner)
    local key = owner or false
    if not cache[key] then
      cache[key] = RecipesByOutput(known, owner)
    end
    return cache[key]
  end
end

local BuildCraft

local function AddSource(problem, itemID, byOutput, depth, inProgress)
  if problem.sources[itemID] then
    return
  end
  local source = {}
  problem.sources[itemID] = source
  local entry = byOutput[itemID]
  if entry and depth < Calc.MAX_DEPTH and not inProgress[entry.recipe] then
    source.craft = BuildCraft(problem, entry.recipe, byOutput, depth + 1, inProgress)
    source.craft.recipeID = entry.id
  end
end

-- Turns a saved recipe into a Calc craft, adding a source for each material it needs.
-- (recipeID and depth are extra fields for the workflow; Calc ignores them.)
BuildCraft = function(problem, recipe, byOutput, depth, inProgress)
  inProgress[recipe] = true
  local craft = { outputQuantity = recipe.outputQuantity, materials = {}, vendorMats = {}, depth = depth }
  for _, reagent in ipairs(recipe.reagents) do
    local vendor = VendorPrice(reagent.itemID)
    if vendor then
      table.insert(craft.vendorMats, { itemID = reagent.itemID, quantity = reagent.quantity, price = vendor })
    else
      table.insert(craft.materials, { itemID = reagent.itemID, quantity = reagent.quantity })
      AddSource(problem, reagent.itemID, byOutput, depth, inProgress)
    end
  end
  inProgress[recipe] = nil
  return craft
end

-- Builds the Calc problem for one recipe (without prices yet).
-- Returns nil, reason if it can't make money from vendor sales whatever the AH prices.
local function Prepare(recipe, byOutput)
  if not recipe.outputItemID then
    return nil, "no item output"
  end
  local sell = SellPrice(recipe.outputItemID)
  if sell == nil then
    return nil, "loading item data"
  end
  if sell == 0 then
    return nil, "no vendor price"
  end
  local problem = { revenuePerCraft = sell * recipe.outputQuantity, sources = {} }
  problem.recipe = BuildCraft(problem, recipe, byOutput, 0, {})
  if #problem.recipe.materials == 0 then
    return nil, "no auction house materials"
  end
  local vendorCost = 0
  for _, mat in ipairs(problem.recipe.vendorMats) do
    vendorCost = vendorCost + mat.price * mat.quantity
  end
  if problem.revenuePerCraft <= vendorCost then
    return nil, "vendor materials cost more than it sells for"
  end
  return problem
end

-- Fills in listings from the snapshot and works out the peak. Returns a result row, or nil, reason, isRed.
local function Evaluate(recipeID, recipe, byOutput, maxCrafts, budget, owner)
  local problem, reason = Prepare(recipe, byOutput)
  if not problem then
    return nil, reason
  end

  local moreListings, missing = false, nil
  for itemID, source in pairs(problem.sources) do
    local override = ns.db.priceOverrides[itemID]
    local snap = ns.Prices.snapshot[itemID]
    if override then
      source.listings = { { price = override, quantity = math.huge } }
    elseif snap then
      source.listings = snap.listings
      moreListings = moreListings or not snap.full
    else
      missing = missing or itemID
    end
  end

  local bundles
  if ns.db.noVendorLeftovers then
    bundles = {}
    for itemID in pairs(ns.db.vendorItems) do
      local _, bundle = ns.Merchant.Known(itemID)
      bundles[itemID] = bundle
    end
  end
  local function FindPeak(limit)
    if bundles then
      return Calc.FindPeakWholeBundles(problem, maxCrafts, limit, bundles)
    end
    return Calc.FindPeak(problem, maxCrafts, limit)
  end
  local peak = FindPeak(budget)
  -- What the recipe would make with no gold limit, so characters compare on the recipe, not their gold.
  local fullProfit = peak.profit
  if peak.limitedByGold then
    fullProfit = FindPeak(nil).profit
  end
  -- Another character's recipe is worked out with no gold limit; its profit within the gold that character had
  -- when last logged in is only for the total on its line.
  local goldProfit = peak.profit
  if owner and ns.db.useGold then
    goldProfit = FindPeak(owner.money or 0).profit
  end
  if peak.crafts == 0 then
    if missing then
      return nil, "no prices loaded for " .. ItemName(missing) .. " (press Refresh)"
    elseif peak.roundedForBundles then
      return nil, "too few crafts to use whole vendor bundles"
    elseif peak.limitedByGold then
      return nil, "not enough gold for one craft"
    end
    return nil, peak.limitedBySupply and "no listings left" or "not profitable at current prices"
  end
  if peak.profit < ns.db.minProfit then
    return nil, "below minimum profit (" .. Money(peak.profit) .. ")", true
  end

  return {
    recipeID = recipeID,
    professionID = recipe.professionID,
    name = recipe.name,
    outputItemID = recipe.outputItemID,
    outputQuantity = recipe.outputQuantity,
    revenue = problem.revenuePerCraft,
    problem = problem,
    peak = peak,
    fullProfit = fullProfit, -- profit with no gold limit (more than peak.profit only when gold limited it)
    goldProfit = goldProfit, -- profit within the character's gold (for this character, peak.profit)
    moreListings = moreListings,
    owner = owner, -- another character who knows the recipe (nil: this character)
    key = owner and (owner.key .. ":" .. recipeID) or recipeID, -- unique per character
  }
end

-- Items to search for: every AH-buyable item (materials and intermediates) of recipes that could profit.
local function ScanCandidates(known)
  local byOutputFor = ByOutputCache(known)
  local seen, list = {}, {}
  for _, entry in ipairs(known) do
    local problem = Prepare(entry.recipe, byOutputFor(entry.owner))
    if problem then
      for itemID in pairs(problem.sources) do
        if not seen[itemID] and not ns.db.priceOverrides[itemID] then
          seen[itemID] = true
          list[#list + 1] = itemID
        end
      end
    end
  end
  return list
end

-- Bag space ----------------------------------------------------------------------------------------

-- Bag slots a recipe's whole batch needs at its fullest moment (found by simulating every craft, see
-- Bags.PeakSlots), against the free slots, and the rounds it takes when working in rounds.
function Flyout.BagSpaceText(r)
  local p = r.peak
  local plan = ns.Bags.PlanFor(r)
  local needed, free = ns.Bags.PeakSlots(plan, p.crafts), ns.Bags.FreeSlots()
  if r.owner then
    -- Another character's bags can't be seen from here.
    return ("Bag space: ~%d slots%s."):format(needed, ns.db.sellAsCraft and ", selling as you craft" or "")
  end
  local text = ("Bag space: ~%d slots%s (%d free)"):format(needed, ns.db.sellAsCraft and ", selling as you craft" or "", free)
  if needed <= free then
    return text .. "."
  end
  local warn = "|cffffa040" .. text
  if not ns.db.useRounds then
    return warn .. ", won't all fit.|r"
  end
  local perRound = ns.Bags.CraftsThatFit(plan, p.crafts, free)
  if perRound == 0 then
    return warn .. ": not one craft fits.|r"
  end
  return warn .. (": ~%d rounds of %d.|r"):format(math.ceil(p.crafts / perRound), perRound)
end

-- Detail lines -------------------------------------------------------------------------------------

-- Returns the lines of a recipe's details: { kind = "section"|"item"|"note"|"total", cells = {...} }.
local function DetailLines(r)
  local p = r.peak
  local lines = {}
  local function add(kind, ...) lines[#lines + 1] = { kind = kind, cells = { ... } } end

  if #p.ah > 0 then
    add("section", "Buy on the auction house", "Qty", "Avg price", "Total")
    for _, bought in ipairs(p.ah) do
      local override = ns.db.priceOverrides[bought.itemID] and (GREY .. " (manual)|r") or ""
      add("item", ItemName(bought.itemID) .. override, bought.units, UnitMoney(bought.avgPrice), Money(bought.cost))
    end
  end
  if #p.vendor > 0 then
    add("section", "Buy from the vendor", "Qty", "Price", "Total")
    for _, bought in ipairs(p.vendor) do
      local _, bundle = ns.Merchant.Known(bought.itemID)
      local inBundles = (bundle and bundle > 1) and (GREY .. (" (%d x %d)"):format(bought.units / bundle, bundle) .. "|r") or ""
      add("item", ItemName(bought.itemID) .. inBundles, bought.units, UnitMoney(bought.price), Money(bought.cost))
    end
  end
  if #p.intermediates > 0 then
    add("section", "Craft first", "Crafts", "", "")
    for _, made in ipairs(p.intermediates) do
      add("item", ItemName(made.itemID), made.crafts, "", "")
    end
  end
  add("section", "Sell to the vendor", "Qty", "Price", "Total")
  add("item", ItemName(r.outputItemID), p.crafts * r.outputQuantity, UnitMoney(r.revenue / r.outputQuantity),
    Money(p.crafts * r.revenue))

  add("total", "Spend", "", "", Money(p.spent))
  add("total", "Profit", "", "", GREEN .. Money(p.profit) .. "|r")

  if p.limitedByGold then
    add("note", "Limited by the gold you have.")
  end
  if p.limitedBySupply then
    add("note", r.moreListings and "Limited by supply: more listings may exist." or "Limited by supply.")
  end
  if p.capped then
    add("note", ("Stopped at the %d craft limit."):format(p.crafts))
  end
  if p.roundedForBundles then
    add("note", "Rounded down so vendor items are bought in whole bundles.")
  end
  if ns.db.showBagSpace then
    add("note", Flyout.BagSpaceText(r))
  end
  return lines
end

-- A pooled line of four cells inside a row's detail area.
local function GetDetailLine(row, i)
  row.lines = row.lines or {}
  if row.lines[i] then
    return row.lines[i]
  end
  local line = {}
  for c, column in ipairs(DETAIL_COLUMNS) do
    local cell = row.detail:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    cell:SetWidth(column[2])
    cell:SetJustifyH(column[3])
    cell:SetWordWrap(false)
    line[c] = cell
  end
  row.lines[i] = line
  return line
end

local function LayoutDetail(row, r)
  local lines = DetailLines(r)
  local y = 0
  for i, entry in ipairs(lines) do
    local line = GetDetailLine(row, i)
    local font = (entry.kind == "section" or entry.kind == "total") and "GameFontNormalSmall" or "GameFontHighlightSmall"
    if entry.kind == "section" and i > 1 then
      y = y + 4
    end
    for c, cell in ipairs(line) do
      local column = DETAIL_COLUMNS[c]
      cell:SetFontObject(font)
      cell:ClearAllPoints()
      if entry.kind == "note" and c == 1 then
        cell:SetPoint("TOPLEFT", row.detail, "TOPLEFT", column[1], -y)
        cell:SetWidth(ROW_WIDTH - column[1] - 4)
        cell:SetText(GREY .. entry.cells[1] .. "|r")
      else
        cell:SetPoint("TOPLEFT", row.detail, "TOPLEFT", (entry.kind == "item" and c == 1) and column[1] + 8 or column[1], -y)
        cell:SetWidth(column[2])
        local value = entry.cells[c]
        cell:SetText(value ~= nil and tostring(value) or "")
      end
      cell:Show()
    end
    y = y + 14
  end
  for i = #lines + 1, #(row.lines or {}) do
    for _, cell in ipairs(row.lines[i]) do
      cell:Hide()
    end
  end
  row.detail:SetHeight(y)
  return y
end

-- Recipe rows --------------------------------------------------------------------------------------

local function GetRow(i)
  if rows[i] then
    return rows[i]
  end
  local row = CreateFrame("Button", nil, content)
  row:SetWidth(ROW_WIDTH)

  -- Auctionator's row look: striped background, highlight on hover, select texture when open.
  row.stripe = row:CreateTexture(nil, "BACKGROUND")
  row.stripe:SetAtlas("auctionhouse-rowstripe-1")
  row.stripe:SetPoint("TOPLEFT")
  row.stripe:SetPoint("TOPRIGHT")
  row.stripe:SetHeight(ROW_HEIGHT)

  row.selected = row:CreateTexture(nil, "ARTWORK")
  row.selected:SetAtlas("auctionhouse-ui-row-select")
  row.selected:SetBlendMode("ADD")
  row.selected:SetPoint("TOPLEFT")
  row.selected:SetPoint("TOPRIGHT")
  row.selected:SetHeight(ROW_HEIGHT)

  row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
  row.highlight:SetAtlas("auctionhouse-ui-row-highlight")
  row.highlight:SetBlendMode("ADD")
  row.highlight:SetPoint("TOPLEFT")
  row.highlight:SetPoint("TOPRIGHT")
  row.highlight:SetHeight(ROW_HEIGHT)

  row.cells = {}
  for c, column in ipairs(COLUMNS) do
    local cell = row:CreateFontString(nil, "OVERLAY", c == 1 and "GameFontNormal" or "GameFontHighlight")
    cell:SetPoint("TOPLEFT", column[2] + (c == 1 and 6 or 0), -4)
    cell:SetWidth(column[3] - (c == 1 and 6 or 4))
    cell:SetJustifyH(column[4])
    cell:SetWordWrap(false)
    row.cells[c] = cell
  end

  -- The second line of a character header (see Layout).
  row.subLabel = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.subLabel:SetPoint("TOPLEFT", COLUMNS[1][2] + 24, -ROW_HEIGHT + 4)
  row.subLabel:SetJustifyH("LEFT")
  row.subValue = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.subValue:SetPoint("TOPLEFT", COLUMNS[2][2], -ROW_HEIGHT + 4)
  row.subValue:SetWidth(COLUMNS[2][3] + COLUMNS[3][3] - 4)
  row.subValue:SetJustifyH("RIGHT")
  row.subValue:SetWordWrap(false)

  row.detail = CreateFrame("Frame", nil, row)
  row.detail:SetPoint("TOPLEFT", 0, -ROW_HEIGHT - 4)
  row.detail:SetWidth(ROW_WIDTH)

  row.buy = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  row.buy:SetSize(110, 22)
  row.buy:SetPoint("TOPLEFT", row.detail, "BOTTOMLEFT", 14, -6)
  row.buy:SetText("Buy on AH")
  row.buy:SetScript("OnClick", function(self)
    Flyout.Buy(self:GetParent().item.recipeID)
  end)

  -- A character header opens or closes its group; a recipe row opens or closes its details.
  row:SetScript("OnClick", function(self)
    local item = self.item
    if item.header then
      openGroups[item.groupKey] = not item.open
    else
      expandedKey = (expandedKey ~= item.key) and item.key or nil
    end
    Flyout.Layout()
  end)
  row:SetScript("OnEnter", function(self)
    if self.item and self.item.header then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(self.item.name)
      local item = self.item
      GameTooltip:AddLine(("Total profit of %d recipes"):format(item.count), 1, 1, 1)
      if ns.db.useGold then
        GameTooltip:AddDoubleLine(item.mine and "With your gold:" or "With the gold they had last login:", Money(item.total), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("With no gold limit:", Money(item.fullTotal), 1, 1, 1, 1, 1, 1)
      else
        GameTooltip:AddDoubleLine("Total:", Money(item.fullTotal), 1, 1, 1, 1, 1, 1)
      end
      GameTooltip:AddLine("Each recipe's best profit added up. Recipes that use the same materials can't all reach theirs.", nil, nil, nil, true)
      GameTooltip:Show()
    end
  end)
  row:SetScript("OnLeave", GameTooltip_Hide)

  rows[i] = row
  return row
end

local PLUS = "|TInterface\\Buttons\\UI-PlusButton-Up:14:14:0:0|t "
local MINUS = "|TInterface\\Buttons\\UI-MinusButton-Up:14:14:0:0|t "
local INDENT = 14 -- recipe names under a character header
local HEADER_HEIGHT = ROW_HEIGHT + 12 -- a character line with its "no gold limit" total underneath

-- What to show, in order. With only this character's recipes: just the recipes, best first. With other
-- characters' recipes too: a header per character (this one first, then the others by total profit), each
-- followed by its recipes when open. This character's group starts open, the others closed.
local function BuildDisplay()
  local groups, byKey = {}, {}
  for _, r in ipairs(results) do
    local groupKey = r.owner and r.owner.key or "me"
    local group = byKey[groupKey]
    if not group then
      local name = r.owner and r.owner.name or UnitName("player")
      local colored = r.owner and ns.Recipes.ColoredName(r.owner)
        or ns.Recipes.ColoredName({ name = name, class = select(2, UnitClass("player")) })
      group = { header = true, groupKey = groupKey, name = name, colored = colored, total = 0, fullTotal = 0, count = 0,
        recipes = {}, mine = not r.owner }
      byKey[groupKey] = group
      groups[#groups + 1] = group
    end
    group.total = group.total + r.goldProfit
    group.fullTotal = group.fullTotal + r.fullProfit
    group.count = group.count + 1
    group.recipes[#group.recipes + 1] = r
  end

  local list = {}
  if #groups == 1 and groups[1].mine then
    for _, r in ipairs(results) do
      list[#list + 1] = r
    end
    return list, false
  end
  table.sort(groups, function(a, b)
    if a.mine ~= b.mine then
      return a.mine
    end
    return a.fullTotal > b.fullTotal -- compared on the recipes, not the characters' gold
  end)
  for _, group in ipairs(groups) do
    local open = openGroups[group.groupKey]
    if open == nil then
      open = group.mine
    end
    group.open = open
    list[#list + 1] = group
    if open then
      for _, r in ipairs(group.recipes) do
        list[#list + 1] = r
      end
    end
  end
  return list, true
end

function Flyout.Layout()
  local grouped
  display, grouped = BuildDisplay()
  local y = 0
  for i, item in ipairs(display) do
    local row = GetRow(i)
    row.item = item
    local name = row.cells[1]
    name:ClearAllPoints()
    local indent = (grouped and not item.header) and INDENT or 0
    name:SetPoint("TOPLEFT", COLUMNS[1][2] + 6 + indent, -4)
    name:SetWidth(COLUMNS[1][3] - 6 - indent)
    local height = ROW_HEIGHT
    row.subLabel:Hide()
    row.subValue:Hide()
    local band = (item.header and ns.db.useGold) and HEADER_HEIGHT or ROW_HEIGHT -- stripe and hover highlight
    row.stripe:SetHeight(band)
    row.highlight:SetHeight(band)
    if item.header then
      name:SetText((item.open and MINUS or PLUS) .. item.colored .. GREY .. (" (%d)"):format(item.count) .. "|r")
      row.cells[2]:SetText("")
      row.cells[4]:SetText("")
      if ns.db.useGold then
        -- Two lines, the amounts lined up in the Profit column: within the character's gold, and below it in
        -- brackets what its recipes make with no gold limit.
        row.cells[3]:SetText(GREEN .. Money(item.total) .. "|r")
        row.subLabel:SetText(GREY .. "no gold limit|r")
        row.subValue:SetText(GREY .. "(" .. Money(item.fullTotal) .. ")|r")
        row.subLabel:Show()
        row.subValue:Show()
        height = HEADER_HEIGHT
      else
        row.cells[3]:SetText(GREEN .. Money(item.fullTotal) .. "|r")
      end
      row.stripe:Show()
      row.detail:Hide()
      row.buy:Hide()
      row.selected:Hide()
    else
      local r = item
      name:SetText(r.best and (BEST .. r.name .. "|r") or r.name)
      row.cells[2]:SetText(r.peak.crafts)
      row.cells[3]:SetText(GREEN .. Money(r.peak.profit) .. "|r")
      row.cells[4]:SetText(Money(r.peak.profitPerCraft))
      row.stripe:SetShown(not grouped and i % 2 == 1)
      if expandedKey == r.key then
        -- Another character's recipe has no Buy button: that character buys and crafts it.
        height = ROW_HEIGHT + 4 + LayoutDetail(row, r) + (r.owner and 8 or 36)
        row.detail:Show()
        row.buy:SetShown(not r.owner)
        row.buy:SetEnabled(buyingID == nil)
        row.selected:Show()
      else
        row.detail:Hide()
        row.buy:Hide()
        row.selected:Hide()
      end
    end
    row:SetHeight(height)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -y)
    row:Show()
    y = y + height
  end
  for i = #display + 1, #rows do
    rows[i]:Hide()
  end
  content:SetHeight(math.max(y, 1))

  if ns.db.showHidden and #hidden > 0 then
    footer.text:SetText(("%d recipes hidden (hover for reasons)"):format(#hidden))
    footer:Show()
  else
    footer:Hide()
  end
  if ns.db.useGold then
    goldText:SetText("Your gold: " .. Money(GetMoney()))
  else
    goldText:SetText(GREY .. "Gold limit off|r")
  end
end

-- Recalculation ------------------------------------------------------------------------------------

local function ShowEmpty(message)
  results, hidden = {}, {}
  emptyText:SetText(message)
  emptyText:Show()
  Flyout.Layout()
end

function Flyout.Refresh()
  if not panel or not panel:IsShown() then
    return
  end
  waitingForItems = false

  local known = ns.Recipes.GetKnown()
  if #known == 0 then
    ShowEmpty("No recipes saved yet.\n\nOpen each of your profession windows once so Crafty Vendor can read your recipes.")
    return
  end
  if not next(ns.Prices.snapshot) and not next(ns.db.priceOverrides) then
    ShowEmpty("No auction house prices loaded yet.\n\nPress Refresh to search for your recipes' materials.")
    return
  end
  emptyText:Hide()

  results, hidden = {}, {}
  local byOutputFor = ByOutputCache(known)
  local maxCrafts = ns.db.maxCrafts
  for _, entry in ipairs(known) do
    local row, reason, red = Evaluate(entry.id, entry.recipe, byOutputFor(entry.owner), maxCrafts,
      Budget(entry.owner), entry.owner)
    if row then
      results[#results + 1] = row
    else
      local name = entry.owner and (entry.recipe.name .. " (" .. entry.owner.name .. ")") or entry.recipe.name
      hidden[#hidden + 1] = { name = name, reason = reason, red = red }
    end
  end
  table.sort(results, function(a, b) return a.peak.profit > b.peak.profit end)
  table.sort(hidden, function(a, b) return a.name < b.name end)

  -- A recipe several characters know can earn more on one of them (intermediates only that character can
  -- make). Compared without the gold limit; the copies that earn most are marked best, unless all earn the same.
  local most, least = {}, {}
  for _, r in ipairs(results) do
    most[r.recipeID] = math.max(most[r.recipeID] or r.fullProfit, r.fullProfit)
    least[r.recipeID] = math.min(least[r.recipeID] or r.fullProfit, r.fullProfit)
  end
  for _, r in ipairs(results) do
    r.best = most[r.recipeID] > least[r.recipeID] and r.fullProfit == most[r.recipeID]
  end

  if #results == 0 then
    emptyText:SetText("No profitable recipes at current prices.")
    emptyText:Show()
  end
  Flyout.Layout()
end

-- Several events can arrive at once (search results, item data); recalculate once after they settle.
function Flyout.RequestRefresh()
  if refreshPending or not panel or not panel:IsShown() then
    return
  end
  refreshPending = true
  C_Timer.After(0.3, function()
    refreshPending = false
    Flyout.Refresh()
  end)
end

function Flyout.Scan()
  local items = ScanCandidates(ns.Recipes.GetKnown())
  if #items == 0 then
    statusText:SetText("Nothing to search for. Open your profession windows first.")
    return
  end
  buyingID = nil
  ns.Prices.Scan(items)
end

local function FindResult(recipeID)
  for _, r in ipairs(results) do
    if r.recipeID == recipeID and not r.owner then -- this character's own copy
      return r
    end
  end
end

-- Buy on AH: search the recipe's AH items again, recalculate its peak with the fresh listings,
-- then put the quantities to buy on a temporary Auctionator shopping list.
function Flyout.Buy(recipeID)
  local r = FindResult(recipeID)
  if not r then
    return
  end
  local name = r.name
  local items = {}
  for itemID in pairs(r.problem.sources) do
    if not ns.db.priceOverrides[itemID] then
      items[#items + 1] = itemID
    end
  end
  buyingID = recipeID
  Flyout.Layout()
  statusText:SetText(("Checking current prices for %s..."):format(name))

  ns.Prices.Scan(items, function()
    buyingID = nil
    Flyout.Refresh()
    local fresh = FindResult(recipeID)
    if not fresh then
      ns.Shopping.Release()
      statusText:SetText(RED .. ("%s is no longer profitable at current prices."):format(name) .. "|r")
      return
    end
    local mats = {}
    for _, bought in ipairs(fresh.peak.ah) do
      if not ns.db.priceOverrides[bought.itemID] then
        mats[#mats + 1] = { itemID = bought.itemID, units = bought.units }
      end
    end
    local ok, reason = ns.Shopping.Create(name, mats, fresh)
    if ok then
      statusText:SetText(("Shopping list \"%s\" is open in Auctionator: %d crafts."):format(
        ns.Shopping.GetActiveName(), fresh.peak.crafts))
    else
      statusText:SetText(RED .. "Couldn't make the shopping list: " .. reason .. "|r")
    end
  end)
end

-- Side tab bar ---------------------------------------------------------------------------------------

-- The shared tab bar on the AH's right edge. Whichever addon gets there first creates it; the open
-- addon window moves it to its own right edge and records its tab index in selTab (0 = none open).
local function GetSideBar()
  if not AuctionHouseFrameTabSideBar then
    local bar = CreateFrame("Frame", nil, AuctionHouseFrame)
    bar:SetWidth(1)
    bar:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT")
    bar:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "BOTTOMRIGHT")
    bar.Tabs = {}
    bar.selTab = 0
    AuctionHouseFrameTabSideBar = bar
  end
  return AuctionHouseFrameTabSideBar
end

local function DockSideBar(anchor)
  local bar = GetSideBar()
  bar:ClearAllPoints()
  bar:SetPoint("TOPLEFT", anchor, "TOPRIGHT")
  bar:SetPoint("BOTTOMLEFT", anchor, "BOTTOMRIGHT")
end

local function SetTabChecked(checked)
  tab:SetChecked(checked)
  tab.Icon:SetTexture(ICON)
  tab.Icon:SetSize(24, 24)
end

local function SetOpen(open)
  local bar = GetSideBar()
  ns.db.flyoutOpen = open
  if open then
    -- Close whichever other addon window is open on the bar (its tab handler toggles it shut).
    for i, other in ipairs(bar.Tabs) do
      if bar.selTab == i and other ~= tab then
        local onMouseUp = other:GetScript("OnMouseUp")
        if onMouseUp then
          onMouseUp(other)
        end
      end
    end
    bar.selTab = tabIndex
    panel:Show()
    DockSideBar(panel)
  else
    if bar.selTab == tabIndex then
      bar.selTab = 0
      DockSideBar(AuctionHouseFrame)
    end
    panel:Hide()
    ns.Shopping.Release()
  end
  SetTabChecked(open)
end

-- Options ------------------------------------------------------------------------------------------

-- Every on/off setting: its key in ns.db, its /cv command, and its text on the Options page and popup.
Flyout.OPTIONS = {
  -- ah = true: also in the flyout's Options popup. section: where it goes on the Options page (Options.lua).
  { key = "useGold", command = "gold", label = "Limit to my gold", section = "search", ah = true,
    tip = "Never recommend spending more than the gold this character has." },
  { key = "showAlts", command = "alts", label = "My other characters' recipes", section = "search", ah = true,
    tip = "Also list profitable recipes your other characters on this realm and faction know, with their name. Each character needs to log in once with Crafty Vendor (and open its profession windows once) to be included." },
  { key = "craftIntermediates", command = "intermediates", label = "Craft intermediates", section = "search", ah = true,
    tip = "Make materials yourself (like bolts from cloth) when that is cheaper than buying them." },
  { key = "noVendorLeftovers", command = "bundles", label = "No leftover vendor items", section = "search",
    tip = "Some vendor items only come in bundles (spices in 5s). Lower the craft count so whole bundles are used and nothing is left in your bags." },
  { key = "showBagSpace", command = "bagspace", label = "Show bag space needed", section = "search",
    tip = "Show in each recipe's details how many bag slots its batch needs and how many you have free." },
  { key = "showHidden", command = "hidden", label = "Show hidden recipes line", section = "search",
    tip = "Show how many recipes are hidden, with the reasons on hover." },
  { key = "useRounds", command = "rounds", label = "Work in rounds", section = "batch",
    tip = "Collect from the mailbox only as much as fits in your bags, craft and sell it, then collect the next round. The rest waits in the mail." },
  { key = "convertAtMailbox", command = "convert", label = "Convert at the mailbox", section = "batch",
    tip = "Working in rounds, when the intermediates need no crafting station and take less room than their materials (20 bolts in a slot hold 40 cloth): collect what fits, make them at the mailbox, then collect again. Bigger rounds, fewer trips." },
  { key = "sellAsCraft", command = "sellascraft", label = "Sell as I craft", section = "batch",
    tip = "Working in rounds, keep room for only about 10 slots of crafted items, because you sell them at a nearby vendor as you go. Bigger rounds, fewer mailbox trips. Leave off when there's no vendor near where you craft." },
  { key = "craftSound", command = "sound", label = "Sound when crafting stops", section = "batch",
    tip = "Ring the auction house bell (and flash WoW on the taskbar) whenever crafting stops: finished, bags full, out of materials or interrupted. Chat says why. Handy when you're away from the screen while it crafts." },
}

local optionsFrame

function Flyout.SetOption(key, value)
  ns.db[key] = value
  if optionsFrame then
    for _, check in ipairs(optionsFrame.checks) do
      check:SetChecked(ns.db[check.key])
    end
  end
  if ns.Options then
    ns.Options.Refresh()
  end
  Flyout.RequestRefresh()
end

-- The flyout's Options popup: the settings used while searching (ah = true in OPTIONS), and a button to the
-- full Crafty Vendor page in the game's Options window.
function Flyout.ToggleOptions()
  if not optionsFrame then
    local shown = {}
    for _, option in ipairs(Flyout.OPTIONS) do
      if option.ah then
        shown[#shown + 1] = option
      end
    end
    optionsFrame = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    optionsFrame:SetBackdrop(ns.BACKDROP)
    optionsFrame:SetBackdropColor(0, 0, 0, 1)
    optionsFrame:SetBackdropBorderColor(1, 1, 1, 1)
    optionsFrame:SetFrameLevel(panel:GetFrameLevel() + 20)
    optionsFrame:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -10, -34)
    optionsFrame:SetSize(230, 44 + #shown * 26)
    optionsFrame:EnableMouse(true)
    optionsFrame.checks = {}
    for i, option in ipairs(shown) do
      local check = CreateFrame("CheckButton", nil, optionsFrame, "UICheckButtonTemplate")
      check:SetSize(24, 24)
      check:SetPoint("TOPLEFT", 8, -6 - (i - 1) * 26)
      check.key = option.key
      local label = check:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
      label:SetPoint("LEFT", check, "RIGHT", 4, 0)
      label:SetText(option.label)
      check:SetScript("OnClick", function(self)
        Flyout.SetOption(self.key, self:GetChecked() and true or false)
      end)
      check:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(option.label)
        GameTooltip:AddLine(option.tip, 1, 1, 1, true)
        GameTooltip:Show()
      end)
      check:SetScript("OnLeave", GameTooltip_Hide)
      check:SetChecked(ns.db[option.key])
      optionsFrame.checks[i] = check
    end
    local more = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
    more:SetSize(150, 22)
    more:SetPoint("BOTTOM", 0, 8)
    more:SetText("All options...")
    more:SetScript("OnClick", function()
      optionsFrame:Hide()
      ns.Options.Open()
    end)
    more:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText("All options")
      GameTooltip:AddLine("Open the Crafty Vendor page of the game's Options window (also Esc > Options > AddOns > Crafty Vendor, or /cv options).", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    more:SetScript("OnLeave", GameTooltip_Hide)
    optionsFrame:Hide()
  end
  optionsFrame:SetShown(not optionsFrame:IsShown())
end

-- Frame construction (once, on the first auction house visit) ---------------------------------------

local function CreateEditBox(parent, width)
  local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  box:SetSize(width, 20)
  box:SetAutoFocus(false)
  box:SetScript("OnEnterPressed", box.ClearFocus)
  box:SetScript("OnEscapePressed", function(self)
    self.cancelled = true
    self:ClearFocus()
  end)
  return box
end

local function CreateLabel(parent, text)
  local label = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  label:SetText(text)
  return label
end

local function AddTooltip(frame, title, text)
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(title)
    GameTooltip:AddLine(text, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", GameTooltip_Hide)
end

-- A column header in Auctionator's style (Blizzard's ColumnDisplayButtonShortTemplate).
local function CreateHeader(parent, column)
  local ok, header = pcall(CreateFrame, "Button", nil, parent, "ColumnDisplayButtonShortTemplate")
  if not ok then
    header = CreateFrame("Button", nil, parent)
    header:SetNormalFontObject("GameFontHighlightSmall")
  end
  header:SetSize(column[3], 19)
  header:SetPoint("TOPLEFT", column[2], 0)
  header:SetText(column[1])
  header:EnableMouse(false)
  return header
end

local function CreateUI()
  panel = CreateFrame("Frame", "CraftyVendorFlyout", AuctionHouseFrame, "BackdropTemplate")
  panel:SetWidth(PANEL_WIDTH)
  panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 0, 0)
  panel:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "BOTTOMRIGHT", 0, 0)
  panel:SetBackdrop(ns.BACKDROP)
  panel:SetBackdropColor(0, 0, 0, 1)
  panel:SetBackdropBorderColor(1, 1, 1, 1)
  panel:Hide()
  panel:SetScript("OnShow", Flyout.RequestRefresh)

  -- Header: icon and title, like ATT's window header row.
  local icon = panel:CreateTexture(nil, "ARTWORK")
  icon:SetSize(20, 20)
  icon:SetPoint("TOPLEFT", 10, -10)
  icon:SetTexture(ICON)
  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  title:SetText("Crafty Vendor")

  local refresh = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  refresh:SetSize(80, 22)
  refresh:SetPoint("TOPRIGHT", -10, -9)
  refresh:SetText("Refresh")
  refresh:SetScript("OnClick", Flyout.Scan)
  AddTooltip(refresh, "Refresh", "Search the auction house for the materials of your recipes.")

  local options = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  options:SetSize(70, 22)
  options:SetPoint("RIGHT", refresh, "LEFT", -4, 0)
  options:SetText("Options")
  options:SetScript("OnClick", Flyout.ToggleOptions)

  -- Settings row, laid out like Auctionator's "Search Term:" row.
  local minLabel = CreateLabel(panel, "Min profit:")
  minLabel:SetPoint("TOPLEFT", 14, -44)
  local minProfitBox = CreateEditBox(panel, 90)
  minProfitBox:SetPoint("LEFT", minLabel, "RIGHT", 10, 0)
  minProfitBox:SetText(Calc.FormatMoneyPlain(ns.db.minProfit))
  minProfitBox:SetScript("OnEditFocusLost", function(self)
    local value = Calc.ParseMoney(self:GetText())
    if value and not self.cancelled then
      ns.db.minProfit = value
      Flyout.RequestRefresh()
    end
    self.cancelled = nil
    self:SetText(Calc.FormatMoneyPlain(ns.db.minProfit))
  end)
  AddTooltip(minProfitBox, "Min profit", "Hide recipes whose total profit is below this. Type 416, 4s 16c or 1g 20s.")

  local maxCraftsBox = CreateEditBox(panel, 50)
  maxCraftsBox:SetPoint("TOPRIGHT", -14, -40)
  maxCraftsBox:SetNumeric(true)
  maxCraftsBox:SetText(ns.db.maxCrafts and tostring(ns.db.maxCrafts) or "")
  maxCraftsBox:SetScript("OnEditFocusLost", function(self)
    if not self.cancelled then
      local value = tonumber(self:GetText())
      ns.db.maxCrafts = (value and value >= 1) and math.floor(value) or nil
      Flyout.RequestRefresh()
    end
    self.cancelled = nil
    self:SetText(ns.db.maxCrafts and tostring(ns.db.maxCrafts) or "")
  end)
  AddTooltip(maxCraftsBox, "Max crafts", "Never recommend more than this many crafts of one recipe. Leave empty for no limit.")
  local maxLabel = CreateLabel(panel, "Max crafts:")
  maxLabel:SetPoint("RIGHT", maxCraftsBox, "LEFT", -10, 0)

  statusText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  statusText:SetPoint("TOPLEFT", 14, -68)
  statusText:SetPoint("RIGHT", panel, "RIGHT", -14, 0)
  statusText:SetJustifyH("LEFT")
  statusText:SetWordWrap(false)
  statusText:SetText("")

  -- Recipe table: column headers above an inset, as in Auctionator's results listing.
  local headers = CreateFrame("Frame", nil, panel)
  headers:SetPoint("TOPLEFT", 14, -86)
  headers:SetSize(ROW_WIDTH, 19)
  for _, column in ipairs(COLUMNS) do
    CreateHeader(headers, column)
  end

  local inset = CreateFrame("Frame", nil, panel, "CraftyVendor_InsetTemplate")
  inset:SetPoint("TOPLEFT", 8, -108)
  inset:SetPoint("BOTTOMRIGHT", -8, 30)

  local scroll = ns.CreateScroll(panel, "CraftyVendorScroll")
  scroll:SetPoint("TOPLEFT", inset, "TOPLEFT", 6, -4)
  scroll:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -22, 4)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(ROW_WIDTH, 1)
  scroll:SetScrollChild(content)

  emptyText = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  emptyText:SetPoint("TOPLEFT", inset, "TOPLEFT", 16, -30)
  emptyText:SetPoint("RIGHT", inset, "RIGHT", -16, 0)
  emptyText:SetJustifyH("CENTER")
  emptyText:Hide()

  footer = CreateFrame("Frame", nil, panel)
  footer:SetPoint("BOTTOMLEFT", 14, 8)
  footer:SetSize(230, 18)
  footer:EnableMouse(true)
  footer.text = footer:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  footer.text:SetAllPoints()
  footer.text:SetJustifyH("LEFT")
  footer:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Hidden recipes")
    local shown = 0
    for _, h in ipairs(hidden) do
      if shown >= 30 then
        GameTooltip:AddLine(("...and %d more"):format(#hidden - shown), 0.6, 0.6, 0.6)
        break
      end
      local reason = h.red and (RED .. h.reason .. "|r") or (GREY .. h.reason .. "|r")
      GameTooltip:AddLine(h.name .. ": " .. reason, 1, 1, 1)
      shown = shown + 1
    end
    GameTooltip:Show()
  end)
  footer:SetScript("OnLeave", GameTooltip_Hide)
  footer:Hide()

  goldText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  goldText:SetPoint("BOTTOMRIGHT", -14, 12)
  goldText:SetJustifyH("RIGHT")

  -- Our tab on the shared side bar, below any tabs already there (AllTheThings uses the first slot).
  local bar = GetSideBar()
  tab = CreateFrame("Frame", nil, bar, "CraftyVendor_Tab")
  table.insert(bar.Tabs, tab)
  tabIndex = #bar.Tabs
  tab:SetPoint("TOPLEFT", bar, "TOPRIGHT", -2, -52 - (tabIndex - 1) * 48)
  tab:SetCustomOnMouseUpHandler(function()
    SetOpen(not panel:IsShown())
  end)
  SetTabChecked(false)
end

-- Wiring --------------------------------------------------------------------------------------------

ns.Prices.OnChanged = Flyout.RequestRefresh
ns.Prices.OnProgress = function(done, total, finished)
  if not statusText then
    return
  end
  if finished then
    statusText:SetText(("Searched %d items."):format(total))
    Flyout.RequestRefresh()
  else
    statusText:SetText(("Searching the auction house: %d / %d"):format(done, total))
  end
end

-- The AH UI is load-on-demand: on the first visit AuctionHouseFrame may not exist until the game has
-- handled this event, so attach on the next frame (after other addons have set up the side bar).
ns.On("AUCTION_HOUSE_SHOW", function()
  C_Timer.After(0, function()
    if not AuctionHouseFrame then
      return
    end
    if not panel then
      CreateUI()
    end
    SetOpen(ns.db.flyoutOpen)
  end)
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  buyingID = nil
  if AuctionHouseFrameTabSideBar and tabIndex and AuctionHouseFrameTabSideBar.selTab == tabIndex then
    AuctionHouseFrameTabSideBar.selTab = 0
  end
end)

-- Auctionator full scans: show their progress in the status line. Auctionator announces scans on its
-- internal event bus (the same events its own "Auctionator" tab status listens to), so this is guarded.
local scanListener = {}
function scanListener:ReceiveEvent(event, progress)
  if not statusText then
    return
  end
  local full, incremental = Auctionator.FullScan.Events, Auctionator.IncrementalScan.Events
  if event == full.ScanStart or event == incremental.ScanStart then
    statusText:SetText("Auctionator full scan running: 0%")
  elseif event == full.ScanProgress or event == incremental.ScanProgress then
    if type(progress) == "number" then
      statusText:SetText(("Auctionator full scan running: %d%%"):format(math.floor(progress * 100)))
    end
  elseif event == full.ScanComplete or event == incremental.ScanComplete then
    statusText:SetText("Auctionator full scan finished.")
  elseif event == full.ScanFailed or event == incremental.ScanFailed then
    statusText:SetText("Auctionator full scan stopped.")
  end
end

local function ListenForScans()
  if scanListener.registered then
    return
  end
  local A = Auctionator
  if not (A and A.EventBus and A.FullScan and A.FullScan.Events and A.IncrementalScan and A.IncrementalScan.Events) then
    return
  end
  local full, incremental = A.FullScan.Events, A.IncrementalScan.Events
  scanListener.registered = pcall(A.EventBus.Register, A.EventBus, scanListener, {
    full.ScanStart, full.ScanProgress, full.ScanComplete, full.ScanFailed,
    incremental.ScanStart, incremental.ScanProgress, incremental.ScanComplete, incremental.ScanFailed,
  })
end

ns.On("AUCTION_HOUSE_SHOW", ListenForScans)

ns.On("GET_ITEM_INFO_RECEIVED", function()
  if waitingForItems then
    Flyout.RequestRefresh()
  end
end)

-- Spending changes what the character can afford.
ns.On("PLAYER_MONEY", function()
  if ns.db.useGold then
    Flyout.RequestRefresh()
  end
end)
