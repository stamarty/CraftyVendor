-- Products.lua: running profit per finished product (the recipe a batch was for, e.g. Linen Bag; never its
-- intermediates), kept for this character and for the whole account.
-- Only batches count: their spend and their sales through the batch window's Sell button. A batch is added
-- when it is finished or dismissed; the open batch is shown live on top of that.

local _, ns = ...

local Products = {}
ns.Products = Products

local function Add(book, name, crafts, sold, revenue, spent)
  local entry = book[name]
  if not entry then
    entry = { crafts = 0, sold = 0, revenue = 0, spent = 0, batches = 0 }
    book[name] = entry
  end
  entry.crafts = entry.crafts + crafts
  entry.sold = entry.sold + sold
  entry.revenue = entry.revenue + revenue
  entry.spent = entry.spent + spent
  entry.batches = entry.batches + 1
end

-- Adds one finished batch to the character's and the account's records.
function Products.Record(name, crafts, sold, revenue, spent)
  Add(ns.charDB.products, name, crafts, sold, revenue, spent)
  Add(ns.db.products, name, crafts, sold, revenue, spent)
end

-- Rows for the Products tab, best profit first: { name, crafts, sold, revenue, spent, profit, open }.
-- scope is "character" or "account". The open batch (this character's) is included live.
function Products.Rows(scope)
  local book = scope == "account" and ns.db.products or ns.charDB.products
  local rows, byName = {}, {}
  for name, entry in pairs(book) do
    local row = { name = name, crafts = entry.crafts, sold = entry.sold, revenue = entry.revenue, spent = entry.spent }
    rows[#rows + 1] = row
    byName[name] = row
  end
  for _, b in ipairs(ns.Batch.All()) do
    local row = byName[b.name]
    if not row then
      row = { name = b.name, crafts = 0, sold = 0, revenue = 0, spent = 0 }
      rows[#rows + 1] = row
      byName[b.name] = row
    end
    local final = b.crafts[#b.crafts]
    row.crafts = row.crafts + final.done
    row.sold = row.sold + b.sold
    row.revenue = row.revenue + b.revenue
    row.spent = row.spent + b.spentAH + b.spentVendor
    row.open = true
  end
  for _, row in ipairs(rows) do
    row.profit = row.revenue - row.spent
  end
  table.sort(rows, function(a, c) return a.profit > c.profit end)
  return rows
end

-- Batches finished before this feature existed are in the character's batch log: count them once.
ns.On("PLAYER_LOGIN", function()
  if ns.charDB.productsSeeded then
    return
  end
  ns.charDB.productsSeeded = true
  for _, logged in ipairs(ns.charDB.batchLog) do
    Products.Record(logged.name, logged.crafts or 0, logged.sold or 0, logged.revenue or 0,
      (logged.spentAH or 0) + (logged.spentVendor or 0))
  end
end)
