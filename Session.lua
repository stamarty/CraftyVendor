-- Session.lua: totals for one play session on a character, across every batch worked on.
-- A session starts when the character logs in (a /reload keeps it going) or when the player resets it.
-- Spend and sales are the real amounts from purchases and sales, not the flyout's estimate; the estimate
-- (the sum of each batch's planned profit) is kept alongside for comparison.
-- Ended sessions move to CraftyVendorCharDB.history until the player clears it.

local _, ns = ...

local Session = {}
ns.Session = Session

local MAX_HISTORY = 50

Session.OnChanged = nil -- function(), set by Workflow.lua / Summary.lua

local function Changed()
  if Session.OnChanged then
    Session.OnChanged()
  end
end

local function New()
  return {
    started = time(),
    ah = {},      -- [itemID] = { units, cost }
    vendor = {},  -- [itemID] = { units, cost }
    sold = {},    -- [itemID] = { units, revenue }
    crafts = {},  -- [recipe name] = count
    spentAH = 0, spentVendor = 0, revenue = 0, estimate = 0, batches = 0,
  }
end

-- The current session, created on first use.
function Session.Get()
  if not ns.charDB.session then
    ns.charDB.session = New()
  end
  return ns.charDB.session
end

local function HasActivity(s)
  return s and (s.batches > 0 or s.spentAH > 0 or s.spentVendor > 0 or s.revenue > 0 or next(s.crafts) ~= nil)
end

local function Add(map, itemID, units, amount, field)
  local entry = map[itemID]
  if not entry then
    entry = { units = 0, [field] = 0 }
    map[itemID] = entry
  end
  entry.units = entry.units + units
  entry[field] = entry[field] + amount
end

function Session.AddAH(itemID, units, cost)
  local s = Session.Get()
  Add(s.ah, itemID, units, cost or 0, "cost")
  s.spentAH = s.spentAH + (cost or 0)
  Changed()
end

function Session.AddVendor(itemID, units, cost)
  local s = Session.Get()
  Add(s.vendor, itemID, units, cost, "cost")
  s.spentVendor = s.spentVendor + cost
  Changed()
end

function Session.AddSale(itemID, units, revenue)
  local s = Session.Get()
  Add(s.sold, itemID, units, revenue, "revenue")
  s.revenue = s.revenue + revenue
  Changed()
end

function Session.AddCraft(recipeName)
  local s = Session.Get()
  s.crafts[recipeName] = (s.crafts[recipeName] or 0) + 1
  Changed()
end

function Session.AddBatch(estimatedProfit)
  local s = Session.Get()
  s.batches = s.batches + 1
  s.estimate = s.estimate + (estimatedProfit or 0)
  Changed()
end

-- A batch's estimate changed (it was resized to what was bought). Batches started before this session are
-- counted live by Session.Estimate, so only those started in it change the stored total.
function Session.AdjustEstimate(b, delta)
  local s = Session.Get()
  if (b.created or 0) >= (s.started or 0) then
    s.estimate = s.estimate + delta
    Changed()
  end
end

-- Estimated profit of every batch in the session, including the open batch even if it was started before
-- this session (e.g. last login). Returns the estimate and the number of batches it covers.
function Session.Estimate(s)
  local estimate, batches = s.estimate, s.batches
  if s == ns.charDB.session then
    for _, b in ipairs(ns.Batch.All()) do
      if b.estimate and (b.created or 0) < s.started then
        estimate, batches = estimate + b.estimate, batches + 1
      end
    end
  end
  return estimate, batches
end

function Session.Profit(s)
  return s.revenue - s.spentAH - s.spentVendor
end

function Session.TotalCrafts(s)
  local total = 0
  for _, count in pairs(s.crafts) do
    total = total + count
  end
  return total
end

-- Ends the current session: it goes to the history (if anything happened in it) and a new one begins.
function Session.Reset()
  local s = ns.charDB.session
  if HasActivity(s) then
    s.ended = time()
    table.insert(ns.charDB.history, s)
    while #ns.charDB.history > MAX_HISTORY do
      table.remove(ns.charDB.history, 1)
    end
  end
  ns.charDB.session = New()
  Changed()
end

function Session.ClearHistory()
  wipe(ns.charDB.history)
  Changed()
end

-- A fresh login starts a new session; a /reload doesn't.
ns.On("PLAYER_ENTERING_WORLD", function(_, isInitialLogin)
  if isInitialLogin then
    Session.Reset()
  end
end)
