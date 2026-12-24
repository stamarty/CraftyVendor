-- Summary.lua: the session summary window (/cv summary, or Summary on the workflow panel).
-- Shows the current session or, with the arrows, earlier ones from the history: gold spent on the auction
-- house and at vendors per item, total spend, crafts per recipe, vendor sales and profit.

local _, ns = ...

local Summary = {}
ns.Summary = Summary

local WIDTH, HEIGHT = 390, 470          -- default size; the player can resize it
local MIN_WIDTH, MIN_HEIGHT = 330, 260
local QTY_WIDTH, TOTAL_WIDTH = 55, 105  -- right-hand columns, measured from the right edge
local GREEN, RED, GREY = "|cff40ff40", "|cffff5050", "|cffa0a0a0"
local Money = ns.Money

local frame, content, heading, previous, nextButton, resetButton, clearButton
local tabs, scopes = {}, {}
local lines = {}
local view = "session"   -- "session" or "products"
local scope = "character" -- products tab: "character" or "account"
local viewing = 0 -- 0 = current session, n = n-th most recent session in the history

local function ItemName(itemID)
  return ns.ItemName(itemID) or ("item " .. itemID)
end

local function SessionShown()
  if viewing == 0 then
    return ns.Session.Get()
  end
  local history = ns.charDB.history
  return history[#history - viewing + 1]
end

local function Duration(seconds)
  local hours, minutes = math.floor(seconds / 3600), math.floor(seconds % 3600 / 60)
  return hours > 0 and ("%dh %dm"):format(hours, minutes) or ("%dm"):format(minutes)
end

-- Lines ------------------------------------------------------------------------------------------------

local function GetLine(i)
  if not lines[i] then
    local line = {}
    line.name = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    line.name:SetJustifyH("LEFT")
    line.name:SetWordWrap(false)
    line.qty = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    line.qty:SetJustifyH("RIGHT")
    line.qty:SetWidth(QTY_WIDTH)
    line.qty:SetWordWrap(false)
    line.total = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    line.total:SetJustifyH("RIGHT")
    line.total:SetWidth(TOTAL_WIDTH)
    line.total:SetWordWrap(false)
    lines[i] = line
  end
  return lines[i]
end

-- Sorted { name, units, amount } from an [itemID] = { units, cost|revenue } map.
local function ItemRows(map, field)
  local rows = {}
  for itemID, entry in pairs(map) do
    rows[#rows + 1] = { name = ItemName(itemID), units = entry.units, amount = entry[field] }
  end
  table.sort(rows, function(a, b) return a.amount > b.amount end)
  return rows
end

local function BuildLines(s)
  local out = {}
  local function add(kind, name, qty, total) out[#out + 1] = { kind = kind, name = name, qty = qty, total = total } end

  add("section", "Auction house", "Qty", "Spent")
  for _, row in ipairs(ItemRows(s.ah, "cost")) do
    add("item", row.name, row.units, Money(row.amount))
  end
  add("total", "Auction house total", "", Money(s.spentAH))

  add("section", "Vendor", "Qty", "Spent")
  for _, row in ipairs(ItemRows(s.vendor, "cost")) do
    add("item", row.name, row.units, Money(row.amount))
  end
  add("total", "Vendor total", "", Money(s.spentVendor))
  add("total", "Total spend", "", Money(s.spentAH + s.spentVendor))

  add("section", "Crafts made", "Crafts", "")
  local crafts = {}
  for name, count in pairs(s.crafts) do
    crafts[#crafts + 1] = { name = name, count = count }
  end
  table.sort(crafts, function(a, b) return a.count > b.count end)
  for _, row in ipairs(crafts) do
    add("item", row.name, row.count, "")
  end
  add("total", "Total crafts", ns.Session.TotalCrafts(s), "")

  add("section", "Vendor sales", "Qty", "Received")
  for _, row in ipairs(ItemRows(s.sold, "revenue")) do
    add("item", row.name, row.units, Money(row.amount))
  end
  add("total", "Total sales", "", Money(s.revenue))

  local profit = ns.Session.Profit(s)
  add("section", "Result", "", "")
  add("total", "Profit (sales - spend)", "", (profit >= 0 and GREEN or RED) .. Money(profit) .. "|r")
  local estimate, batches = ns.Session.Estimate(s)
  local label = viewing == 0 and "Estimated, incl. open batch" or "Estimated"
  add("total", ns.ESTIMATE_COLOR .. ("%s (%d %s)"):format(label, batches, batches == 1 and "recipe" or "recipes") .. "|r", "",
    ns.ESTIMATE_COLOR .. Money(estimate) .. "|r")
  return out
end

-- Products tab: profit per finished product from batches only (sold through the batch window).
local function BuildProductLines()
  local out = {}
  local function add(kind, name, qty, total) out[#out + 1] = { kind = kind, name = name, qty = qty, total = total } end
  local rows = ns.Products.Rows(scope)
  add("section", "Product", "Sold", "Profit")
  local total = 0
  for _, row in ipairs(rows) do
    local name = row.open and (row.name .. GREY .. " (batch open)|r") or row.name
    add("item", name, row.sold, (row.profit >= 0 and GREEN or RED) .. Money(row.profit) .. "|r")
    total = total + row.profit
  end
  if #rows == 0 then
    add("item", GREY .. "No batches finished yet.|r", "", "")
  end
  add("total", "Total profit", "", (total >= 0 and GREEN or RED) .. Money(total) .. "|r")
  return out
end

local function SetSelected(buttons, selected)
  for key, button in pairs(buttons) do
    if key == selected then
      button:LockHighlight()
    else
      button:UnlockHighlight()
    end
  end
end

function Summary.Refresh()
  if not frame or not frame:IsShown() then
    return
  end
  SetSelected(tabs, view)
  SetSelected(scopes, scope)
  local sessionView = view == "session"
  for _, control in ipairs({ previous, nextButton, heading }) do
    control:SetShown(sessionView)
  end
  for _, button in pairs(scopes) do
    button:SetShown(not sessionView)
  end

  local built
  if sessionView then
    local history = ns.charDB.history
    viewing = math.max(0, math.min(viewing, #history))
    local s = SessionShown()
    local ended = s.ended or time()
    heading:SetText(("%s, %s, %s"):format(viewing == 0 and "This session" or "Earlier session",
      date("%b %d %H:%M", s.started), Duration(ended - s.started)))
    previous:SetEnabled(viewing < #history)
    nextButton:SetEnabled(viewing > 0)
    resetButton:SetShown(viewing == 0)
    clearButton:SetShown(viewing > 0)
    built = BuildLines(s)
  else
    resetButton:Hide()
    clearButton:Hide()
    built = BuildProductLines()
  end

  local y = 0
  for i, entry in ipairs(built) do
    local line = GetLine(i)
    if entry.kind == "section" and i > 1 then
      y = y + 6
    end
    local font = entry.kind == "item" and "GameFontHighlightSmall" or "GameFontNormalSmall"
    for _, cell in ipairs({ line.name, line.qty, line.total }) do
      cell:SetFontObject(font)
      cell:Show()
    end
    -- Amounts are anchored to the right edge so they always fit, whatever the window's width.
    local indent = entry.kind == "item" and 10 or 0
    line.total:ClearAllPoints()
    line.total:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, -y)
    line.total:SetText(entry.total or "")
    line.qty:ClearAllPoints()
    line.qty:SetPoint("TOPRIGHT", line.total, "TOPLEFT", -6, 0)
    line.qty:SetText(entry.qty ~= nil and tostring(entry.qty) or "")
    line.name:ClearAllPoints()
    line.name:SetPoint("TOPLEFT", content, "TOPLEFT", indent, -y)
    line.name:SetPoint("RIGHT", line.qty, "LEFT", -6, 0)
    line.name:SetText(entry.name)
    y = y + 15
  end
  for i = #built + 1, #lines do
    lines[i].name:Hide()
    lines[i].qty:Hide()
    lines[i].total:Hide()
  end
  content:SetHeight(math.max(y, 1))
end

-- Frame -------------------------------------------------------------------------------------------------

local function Create()
  frame = CreateFrame("Frame", "CraftyVendorSummary", UIParent, "BackdropTemplate")
  local saved = ns.db.summaryFrame
  frame:SetSize(saved and saved.width or WIDTH, saved and saved.height or HEIGHT)
  frame:SetBackdrop(ns.BACKDROP)
  frame:SetBackdropColor(0, 0, 0, 1)
  frame:SetBackdropBorderColor(1, 1, 1, 1)
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  if frame.SetResizeBounds then
    frame:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT)
  end
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")

  -- Size and position are remembered between sessions.
  local function Save()
    local point, _, relativePoint, x, y = frame:GetPoint()
    ns.db.summaryFrame = { point = point, relativePoint = relativePoint, x = x, y = y,
      width = frame:GetWidth(), height = frame:GetHeight() }
  end
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    Save()
  end)
  if saved and saved.point then
    frame:SetPoint(saved.point, UIParent, saved.relativePoint, saved.x, saved.y)
  else
    frame:SetPoint("CENTER")
  end
  frame:Hide()

  -- Drag corner, bottom right (the same grabber the chat frames use).
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    frame:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    Save()
  end)
  frame:SetScript("OnShow", Summary.Refresh)
  tinsert(UISpecialFrames, "CraftyVendorSummary") -- Escape closes it

  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(20, 20)
  icon:SetPoint("TOPLEFT", 10, -10)
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  title:SetText("Crafty Vendor Summary")

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)

  -- Tabs: this session (with history) and profit per product.
  -- Each sits right of `anchor`, or starts a row at height y.
  local function TabButton(text, width, anchor, y, onClick)
    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    if anchor then
      button:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
    else
      button:SetPoint("TOPLEFT", 10, y)
    end
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    return button
  end
  tabs.session = TabButton("Session", 90, nil, -36, function()
    view = "session"
    Summary.Refresh()
  end)
  tabs.products = TabButton("Products", 90, tabs.session, nil, function()
    view = "products"
    Summary.Refresh()
  end)
  scopes.character = TabButton("This character", 110, nil, -62, function()
    scope = "character"
    Summary.Refresh()
  end)
  scopes.account = TabButton("All characters", 110, scopes.character, nil, function()
    scope = "account"
    Summary.Refresh()
  end)

  previous = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  previous:SetSize(26, 20)
  previous:SetPoint("TOPLEFT", 10, -63)
  previous:SetText("<")
  previous:SetScript("OnClick", function()
    viewing = viewing + 1
    Summary.Refresh()
  end)
  nextButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  nextButton:SetSize(26, 20)
  nextButton:SetPoint("LEFT", previous, "RIGHT", 2, 0)
  nextButton:SetText(">")
  nextButton:SetScript("OnClick", function()
    viewing = viewing - 1
    Summary.Refresh()
  end)
  heading = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  heading:SetPoint("LEFT", nextButton, "RIGHT", 8, 0)
  heading:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
  heading:SetJustifyH("LEFT")

  local inset = CreateFrame("Frame", nil, frame, "CraftyVendor_InsetTemplate")
  inset:SetPoint("TOPLEFT", 8, -90)
  inset:SetPoint("BOTTOMRIGHT", -8, 40)
  local scroll = ns.CreateScroll(frame, "CraftyVendorSummaryScroll")
  scroll:SetPoint("TOPLEFT", inset, "TOPLEFT", 8, -6)
  scroll:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -22, 6)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(WIDTH - 54, 1)
  scroll:SetScrollChild(content)
  -- The content follows the scroll area's width as the window is resized.
  scroll:HookScript("OnSizeChanged", function(_, width)
    content:SetWidth(width)
  end)

  resetButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  resetButton:SetSize(120, 22)
  resetButton:SetPoint("BOTTOMLEFT", 10, 10)
  resetButton:SetText("Reset session")
  resetButton:SetScript("OnClick", function()
    StaticPopup_Show("CRAFTYVENDOR_RESET_SESSION")
  end)

  clearButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  clearButton:SetSize(120, 22)
  clearButton:SetPoint("BOTTOMLEFT", 10, 10)
  clearButton:SetText("Clear history")
  clearButton:SetScript("OnClick", function()
    StaticPopup_Show("CRAFTYVENDOR_CLEAR_HISTORY")
  end)
end

StaticPopupDialogs["CRAFTYVENDOR_RESET_SESSION"] = {
  text = "Start a new Crafty Vendor session? This one moves to the history.",
  button1 = YES,
  button2 = NO,
  OnAccept = function()
    ns.Session.Reset()
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}

StaticPopupDialogs["CRAFTYVENDOR_CLEAR_HISTORY"] = {
  text = "Delete all earlier Crafty Vendor sessions for this character?",
  button1 = YES,
  button2 = NO,
  OnAccept = function()
    ns.Session.ClearHistory()
    viewing = 0
    Summary.Refresh()
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}

function Summary.Toggle()
  if not frame then
    Create()
  end
  if frame:IsShown() then
    frame:Hide()
  else
    viewing = 0
    frame:Show()
  end
end
