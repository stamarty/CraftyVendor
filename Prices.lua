-- Prices.lua: the in-memory listing snapshot and a throttled auction house search queue.
-- Listings are captured from every commodity search result, including searches made in Auctionator
-- or the default UI, so the flyout can use them without searching again.

local _, ns = ...

local Prices = {}
ns.Prices = Prices

-- [itemID] = { listings = { { price = <copper per unit>, quantity = n }, ... }, full = bool, time = <time()> }
-- Listings exclude the player's own auctions and are sorted cheapest first.
Prices.snapshot = {}

-- Set by the flyout.
Prices.OnChanged = nil  -- function(): the snapshot changed
Prices.OnProgress = nil -- function(done, total, finished): search queue progress

local PRICE_SORT = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0
local SORTS = { { sortOrder = PRICE_SORT, reverseSort = false } }
local SEARCH_TIMEOUT = 10 -- seconds to wait for one item's results before moving on

local function SortByPrice(a, b)
  return a.price < b.price
end

-- Copies the current commodity search results for one item into the snapshot.
function Prices.Capture(itemID)
  local count = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  local full = C_AuctionHouse.HasFullCommoditySearchResults(itemID)
  if count == 0 and not full then
    return false -- results not loaded yet
  end
  local listings = {}
  for index = 1, count do
    local result = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, index)
    if result then
      local quantity = result.quantity - (result.numOwnerItems or 0)
      if quantity > 0 then
        listings[#listings + 1] = { price = result.unitPrice, quantity = quantity }
      end
    end
  end
  table.sort(listings, SortByPrice)
  Prices.snapshot[itemID] = { listings = listings, full = full, time = time() }
  if Prices.OnChanged then
    Prices.OnChanged()
  end
  return true
end

-- Search queue: one item at a time, sent only when the AH throttle allows it.
local queue, total, done = {}, 0, 0
local current, sentAt, onDone

local driver = CreateFrame("Frame")
driver:Hide()

local function Progress(finished)
  if Prices.OnProgress then
    Prices.OnProgress(done, total, finished)
  end
end

local function Advance()
  current, sentAt = nil, nil
  done = done + 1
  Progress(false)
end

driver:SetScript("OnUpdate", function(self)
  if current then
    if GetTime() - sentAt > SEARCH_TIMEOUT then
      Advance()
    else
      return
    end
  end
  if #queue == 0 then
    self:Hide()
    Progress(true)
    local callback = onDone
    onDone = nil
    if callback then
      callback()
    end
    return
  end
  if not C_AuctionHouse.IsThrottledMessageSystemReady() then
    return
  end
  current = table.remove(queue, 1)
  sentAt = GetTime()
  C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(current), SORTS, false)
end)

-- Searches the AH for each item ID in turn, then calls callback() if given.
-- Replaces any search already queued (its callback is dropped).
function Prices.Scan(itemIDs, callback)
  queue = {}
  for _, itemID in ipairs(itemIDs) do
    queue[#queue + 1] = itemID
  end
  total, done = #queue, 0
  current, sentAt, onDone = nil, nil, callback
  driver:Show()
  Progress(false)
end

function Prices.Stop()
  queue, current, sentAt, onDone = {}, nil, nil, nil
  driver:Hide()
end

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
  if Prices.Capture(itemID) and itemID == current then
    Advance()
  end
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
  Prices.Stop()
end)
