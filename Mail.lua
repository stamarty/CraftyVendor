-- Mail.lua: takes the batch's auction house purchases out of the mailbox, one attachment at a time.
-- Only attachments whose item is in the batch are taken; mail with cash on delivery is never touched.

local _, ns = ...

local Mail = {}
ns.Mail = Mail

local STEP_INTERVAL = 0.4 -- seconds between attachments; the inbox needs a moment to update

Mail.OnChanged = nil -- function(): mailbox opened/closed or collecting started/stopped

local mailOpen = false
local collecting -- { items = { [itemID] = true } }

local function Changed()
  if Mail.OnChanged then
    Mail.OnChanged()
  end
end

function Mail.IsOpen()
  return mailOpen
end

function Mail.IsBusy()
  return collecting ~= nil
end

local function Stop(reason)
  if not collecting then
    return
  end
  if reason then
    ns.Print(reason)
  end
  collecting = nil
  Changed()
end

-- items: { [itemID] = true } to take all of an item, or a number of units still wanted (stops at 0 or less).
local function Wanted(items, itemID)
  local want = items[itemID]
  return want == true or (type(want) == "number" and want > 0)
end

-- The next inbox attachment to take: mail index, attachment index, item, count. For an item wanted in full
-- ({ [itemID] = true }), the first one found. For a number of units, the biggest attachment that doesn't go
-- over what is still wanted, or else the smallest one, so as few extra units as possible land in the bags.
local function FindAttachment(items)
  local best
  for mail = 1, GetInboxNumItems() do
    local _, _, _, _, _, codAmount, _, hasItem = GetInboxHeaderInfo(mail)
    if hasItem and (codAmount or 0) == 0 then
      for attachment = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
        local _, itemID, _, count = GetInboxItem(mail, attachment)
        if itemID and Wanted(items, itemID) then
          count = count or 1
          local want = items[itemID]
          if want == true then
            return mail, attachment, itemID, count
          end
          local fits = count <= want
          local better = not best
            or (fits and (not best.fits or count > best.count))
            or (not fits and not best.fits and count < best.count)
          if better then
            best = { mail = mail, attachment = attachment, itemID = itemID, count = count, fits = fits }
          end
        end
      end
    end
  end
  if best then
    return best.mail, best.attachment, best.itemID, best.count
  end
end

local function Step()
  if not collecting then
    return
  end
  if not mailOpen then
    Stop("stopped collecting: the mailbox closed.")
    return
  end
  local mail, attachment, itemID, count = FindAttachment(collecting.items)
  if not mail then
    Stop()
    return
  end
  -- Attachments come whole (a stack each), so the last one can bring a few more than wanted.
  TakeInboxItem(mail, attachment)
  if type(collecting.items[itemID]) == "number" then
    collecting.items[itemID] = collecting.items[itemID] - count
  end
  local current = collecting
  C_Timer.After(STEP_INTERVAL, function()
    if collecting == current then
      Step()
    end
  end)
end

-- Takes attachments of the given items from the open mailbox: all of an item ({ [itemID] = true }) or about
-- a number of units ({ [itemID] = n }, whole attachments until at least n are taken).
function Mail.Collect(items)
  if collecting or not mailOpen then
    return
  end
  collecting = { items = items }
  Changed()
  Step()
end

-- True if the open mailbox holds any of the given items.
function Mail.Has(items)
  return mailOpen and FindAttachment(items) ~= nil
end

ns.On("MAIL_SHOW", function()
  mailOpen = true
  Changed()
end)

ns.On("MAIL_INBOX_UPDATE", function()
  if mailOpen then
    Changed()
  end
end)

ns.On("MAIL_CLOSED", function()
  mailOpen = false
  collecting = nil
  Changed()
end)

ns.On("UI_ERROR_MESSAGE", function(_, _, message)
  if collecting and not ns.AnySecret(message) then
    Stop("stopped collecting: " .. tostring(message))
  end
end)
