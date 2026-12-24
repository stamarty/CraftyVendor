-- Workflow.lua: the workflow panel, a movable window listing the open batch's steps with a button for each.
-- Steps tick themselves off (see Batch.lua); the check box beside each step ticks it by hand.

local _, ns = ...

local Workflow = {}
ns.Workflow = Workflow

local WIDTH = 380
local GREEN = "|cff40ff40"
local RED = "|cffff5050"
local GREY = "|cffa0a0a0"

local TITLES = {
  buy = "Buy materials on the auction house",
  mail = "Collect them from the mailbox",
  vendor = "Buy from a vendor",
  station = "Go to a crafting station",
  craft = "Craft",
  sell = "Sell to a vendor",
}

local frame, subtitle, finishButton, summaryButton
local blocks = {} -- per step: { check, title, lines = {}, buttons = {} }

local Money = ns.Money

local function ItemName(itemID)
  return ns.ItemName(itemID) or ("item " .. itemID)
end

-- Building blocks --------------------------------------------------------------------------------------

local function GetLine(block, i)
  if not block.lines[i] then
    local left = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    left:SetJustifyH("LEFT")
    left:SetWordWrap(false)
    left:SetWidth(WIDTH - 170)
    local right = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    right:SetJustifyH("RIGHT")
    right:SetWidth(120)
    block.lines[i] = { left = left, right = right }
  end
  return block.lines[i]
end

local function GetButton(block, i)
  if not block.buttons[i] then
    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetSize(110, 20)
    block.buttons[i] = button
  end
  return block.buttons[i]
end

local function GetBlock(step)
  if not blocks[step] then
    local check = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
    check:SetSize(22, 22)
    check:SetScript("OnClick", function()
      ns.Batch.Toggle(step)
    end)
    check:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText("Tick this step by hand")
      if step == "buy" then
        GameTooltip:AddLine("If you bought less than planned, the batch shrinks to what you bought.", 1, 1, 1, true)
      end
      GameTooltip:Show()
    end)
    check:SetScript("OnLeave", GameTooltip_Hide)
    local text = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    text:SetJustifyH("LEFT")
    blocks[step] = { check = check, title = text, lines = {}, buttons = {} }
  end
  return blocks[step]
end

local function HideBlock(block)
  block.check:Hide()
  block.title:Hide()
  for _, line in ipairs(block.lines) do
    line.left:Hide()
    line.right:Hide()
  end
  for _, button in ipairs(block.buttons) do
    button:Hide()
  end
end

-- Step contents ----------------------------------------------------------------------------------------

-- Returns the lines ({ left, right, button = { text, enabled, onClick, tip } }) for a step.
local function StepLines(step, b, isCurrent)
  local lines = {}
  local function add(left, right, button) lines[#lines + 1] = { left = left, right = right, button = button } end

  if step == "buy" then
    for _, entry in ipairs(b.ah) do
      add(ItemName(entry.itemID), ("%d / %d"):format(math.min(entry.bought, entry.units), entry.units))
    end
    if isCurrent then
      add(GREY .. "Use Buy on AH in the Crafty Vendor flyout.|r")
    end

  elseif step == "mail" then
    local rounds = ns.db.useRounds and b.perCraft
    for _, entry in ipairs(b.ah) do
      add(ItemName(entry.itemID), ("%d / %d collected"):format(math.min(ns.Batch.MailCount(b, entry), entry.units), entry.units))
    end
    local open = ns.Mail.IsOpen()
    if isCurrent or open then
      local note = open and "" or (GREY .. "Open a mailbox.|r")
      local anyToTake = true
      if rounds and open then
        local crafts, take, convert, wanted = ns.Batch.NextRound(b)
        local anyWanted = false
        anyToTake = false
        for itemID, units in pairs(take) do
          anyToTake = anyToTake or units > 0
          anyWanted = anyWanted or (wanted[itemID] or 0) > 0
        end
        local intermediate = b.crafts[1].name
        if crafts == 0 and ns.Batch.ReservedByOthers(b) > 0 then
          note = GREY .. "Bags are full: craft and sell the other recipe first.|r"
        elseif crafts == 0 then
          note = "|cffffa040No bag space: sell or free up slots.|r"
        elseif convert and anyToTake then
          note = ("Collect, then make %s here"):format(intermediate)
        elseif convert and anyWanted then
          note = ("|cffffd100Make %s here, then Collect|r"):format(intermediate)
        elseif anyToTake then
          note = ("Room for %d more crafts' materials"):format(math.max(1, crafts - ns.Batch.CraftsInBags(b)))
        else
          note = GREY .. "This round is collected: craft and sell it.|r"
        end
      end
      add(note, nil, {
        text = ns.Mail.IsBusy() and "Collecting..." or "Collect",
        enabled = open and not ns.Mail.IsBusy() and ns.Mail.Has(ns.Batch.MailItems(b)) and anyToTake,
        onClick = function() ns.Batch.CollectMail(b) end,
        tip = rounds and "Take as much of this batch's items from the mailbox as fits in your bags. The rest waits in the mail."
          or "Take this batch's items out of the mailbox.",
      })
    end

  elseif step == "vendor" then
    local cost, any = 0, false
    for _, entry in ipairs(b.vendor) do
      local bundles = entry.bundle > 1 and (GREY .. (" (%d x %d)"):format(math.ceil(entry.units / entry.bundle), entry.bundle) .. "|r") or ""
      add(ItemName(entry.itemID) .. bundles, ("%d / %d"):format(math.min(entry.bought, entry.units), entry.units))
      local toBuy = math.max(0, ns.Batch.VendorTarget(b, entry) - entry.bought)
      cost = cost + toBuy * entry.price
      any = any or (toBuy > 0 and ns.Merchant.Sells(entry.itemID))
    end
    if isCurrent or ns.Merchant.IsOpen() then
      local rounds = ns.db.useRounds and b.perCraft
      local note
      if not ns.Merchant.IsOpen() then
        note = GREY .. "Visit a vendor that sells these.|r"
      elseif any then
        note = "Costs about " .. Money(cost)
      elseif rounds then
        note = GREY .. "Nothing more to buy this round.|r"
      else
        note = ""
      end
      add(note, nil, {
        text = ns.Merchant.IsBusy() and "Buying..." or "Buy",
        enabled = any and not ns.Merchant.IsBusy(),
        onClick = function() ns.Batch.BuyFromVendor(b) end,
        tip = rounds and "Buy the vendor materials for the crafts your collected materials cover, in whole bundles, leaving room in your bags for what you craft."
          or "Buy the missing vendor materials from this merchant.",
      })
    end

  elseif step == "station" then
    add("Requires: " .. table.concat(b.requirements, ", "))
    if isCurrent then
      add(GREY .. "Ticks off when you open your profession window there.|r")
    end

  elseif step == "craft" then
    -- Each row crafts as many as the materials in the bags allow, so rows can be worked in rounds:
    -- e.g. bolts from this round's cloth, then bags from those bolts.
    for index, craft in ipairs(b.crafts) do
      local left = craft.count - craft.done
      local button
      if left > 0 then
        local ready = ns.Batch.ProfessionOpen(craft)
        local profession = craft.professionName or "profession"
        if ready and ns.Batch.IsCrafting(craft) then
          button = {
            text = "Crafting...",
            enabled = false,
            onClick = function() end,
            tip = ("Crafting %s now: %d to go. Moving or pressing Escape stops it; click Start crafting again to carry on.")
              :format(craft.name, left),
          }
        elseif ready then
          local now = ns.Batch.CraftableNow(craft)
          button = {
            text = now > 0 and "Start crafting" or "Need materials",
            enabled = now > 0,
            onClick = function() ns.Batch.Craft(b, index) end,
            tip = now > 0 and ("Craft %d %s with the materials in your bags."):format(now, craft.name)
              or ("There are no materials for %s in your bags. Craft the step above first, or collect more from the mailbox.")
                :format(craft.name),
          }
        else
          button = {
            text = "Open " .. profession,
            enabled = craft.professionID ~= nil,
            onClick = function() ns.Batch.OpenProfession(b, index) end,
            tip = ("Open your %s window at %s. Then this button crafts them."):format(profession, craft.name),
          }
        end
      end
      add(craft.name, ("%d / %d"):format(math.min(craft.done, craft.count), craft.count), button)
    end

  elseif step == "sell" then
    -- Selling works at any time, not just after crafting, so bags can be emptied while crafting.
    -- Only crafted items actually in the bags count.
    local target = ns.Batch.SellTarget(b)
    add(ItemName(b.outputItemID), ("%d / %d sold"):format(math.min(b.sold, target), target))
    local left = ns.Batch.Sellable(b)
    if isCurrent or (ns.Merchant.IsOpen() and left > 0) then
      add(ns.Merchant.IsOpen() and ("Gets about " .. Money(left * b.sellPrice)) or (GREY .. "Visit any vendor.|r"), nil, {
        text = ns.Merchant.IsBusy() and "Selling..." or ("Sell %d"):format(left),
        enabled = ns.Merchant.IsOpen() and not ns.Merchant.IsBusy() and left > 0,
        onClick = function() ns.Batch.Sell(b) end,
        tip = "Sell exactly the items crafted in this batch. Any others you keep in your bags stay there.",
      })
    end
  end
  return lines
end

-- Layout -------------------------------------------------------------------------------------------------

local function SetButton(button, spec)
  button:SetText(spec.text)
  button:SetEnabled(spec.enabled)
  button:SetScript("OnClick", spec.onClick)
  button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(spec.text)
    GameTooltip:AddLine(spec.tip, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", GameTooltip_Hide)
  button:SetMotionScriptsWhileDisabled(true)
  button:Show()
end

-- A heading and label/amount lines, from y down. Returns the y below them.
local function TotalsBlock(key, heading, entries, y)
  local block = GetBlock(key)
  block.title:ClearAllPoints()
  block.title:SetPoint("TOPLEFT", 14, y)
  block.title:SetFontObject("GameFontNormal")
  block.title:SetText(heading)
  block.title:Show()
  y = y - 17
  for i, entry in ipairs(entries) do
    local line = GetLine(block, i)
    line.left:ClearAllPoints()
    line.left:SetPoint("TOPLEFT", 22, y)
    line.left:SetText(entry[1])
    line.left:Show()
    line.right:ClearAllPoints()
    line.right:SetPoint("TOPRIGHT", -14, y)
    line.right:SetText(entry[2])
    line.right:Show()
    y = y - 15
  end
  return y
end

function Workflow.Refresh()
  if not frame or not frame:IsShown() then
    return
  end
  local recipes = ns.Batch.All()
  for _, block in pairs(blocks) do
    HideBlock(block)
  end
  if #recipes == 0 then
    subtitle:SetText(GREY .. "No batch open. Press Buy on AH in the flyout to start one.|r")
    finishButton:Hide()
    frame:SetHeight(94)
    return
  end

  local names = {}
  for _, b in ipairs(recipes) do
    names[#names + 1] = ("%s x%d"):format(b.name, b.plannedCrafts)
  end
  subtitle:SetText(table.concat(names, ", "))

  local function Skipped(b, step)
    return (step == "vendor" and #b.vendor == 0) or (step == "station" and #b.requirements == 0)
  end

  local current = ns.Batch.CurrentStepAll()
  local y, number = -60, 0
  for _, step in ipairs(ns.Batch.STEPS) do
    local skippedByAll = true
    for _, b in ipairs(recipes) do
      skippedByAll = skippedByAll and Skipped(b, step)
    end
    if not skippedByAll then
      number = number + 1
      local block = GetBlock(step)
      local isCurrent = step == current
      local done = ns.Batch.StepDone(step)

      block.check:ClearAllPoints()
      block.check:SetPoint("TOPLEFT", 8, y + 3)
      block.check:SetChecked(done)
      block.check:Show()
      block.title:ClearAllPoints()
      block.title:SetPoint("TOPLEFT", 34, y)
      block.title:SetFontObject(isCurrent and "GameFontNormal" or (done and "GameFontDisable" or "GameFontHighlight"))
      block.title:SetText(("%d. %s"):format(number, TITLES[step]))
      block.title:Show()
      y = y - 18

      -- Every recipe's lines for this step. Done steps fold to their title, except crafting, whose counts
      -- stay useful. With several recipes, steps listing materials name the recipe above its lines.
      local specs = {}
      for _, b in ipairs(recipes) do
        if not Skipped(b, step) and (not b.done[step] or step == "craft") then
          local lines = StepLines(step, b, step == ns.Batch.CurrentStep(b))
          if #recipes > 1 and #lines > 0 and (step == "buy" or step == "mail" or step == "vendor") then
            specs[#specs + 1] = { left = "|cffffd100" .. b.name .. "|r" }
          end
          for _, spec in ipairs(lines) do
            specs[#specs + 1] = spec
          end
        end
      end
      local buttonIndex = 0
      for i, spec in ipairs(specs) do
        local line = GetLine(block, i)
        line.left:ClearAllPoints()
        line.left:SetPoint("TOPLEFT", 40, y)
        line.left:SetText(spec.left or "")
        line.left:Show()
        line.right:ClearAllPoints()
        line.right:SetPoint("TOPRIGHT", spec.button and -128 or -14, y)
        line.right:SetText(spec.right or "")
        line.right:Show()
        if spec.button then
          buttonIndex = buttonIndex + 1
          local button = GetButton(block, buttonIndex)
          button:ClearAllPoints()
          button:SetPoint("TOPRIGHT", -12, y + 3)
          SetButton(button, spec.button)
          y = y - 22
        else
          y = y - 15
        end
      end
      y = y - 6
    end
  end

  -- This batch's totals so far (all its recipes), then closing the batch (step 7: back to the AH).
  -- Session totals live in the Crafty Vendor Summary window (the Summary button).
  local totals = ns.Batch.Totals()
  local profit = totals.revenue - totals.spentAH - totals.spentVendor
  y = TotalsBlock("batchTotals", "This batch", {
    { "Spent on the auction house", Money(totals.spentAH) },
    { "Spent at vendors", Money(totals.spentVendor) },
    { "Vendor sales", Money(totals.revenue) },
    { "Profit so far", (profit >= 0 and GREEN or RED) .. Money(profit) .. "|r" },
    { ns.ESTIMATE_COLOR .. "Estimated profit|r", ns.ESTIMATE_COLOR .. Money(totals.estimate) .. "|r" },
  }, y - 4)

  finishButton:SetText(current and "Dismiss batch" or "Finish batch")
  finishButton:Show()
  frame:SetHeight(-y + 40)
end

-- Frame ----------------------------------------------------------------------------------------------------

local function SavePosition()
  local point, _, relativePoint, x, y = frame:GetPoint()
  ns.db.workflowPos = { point = point, relativePoint = relativePoint, x = x, y = y }
end

local function Create()
  frame = CreateFrame("Frame", "CraftyVendorWorkflow", UIParent, "BackdropTemplate")
  frame:SetWidth(WIDTH)
  frame:SetBackdrop(ns.BACKDROP)
  frame:SetBackdropColor(0, 0, 0, 1)
  frame:SetBackdropBorderColor(1, 1, 1, 1)
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SavePosition()
  end)
  local pos = ns.db.workflowPos
  if pos then
    frame:SetPoint(pos.point, UIParent, pos.relativePoint, pos.x, pos.y)
  else
    frame:SetPoint("RIGHT", UIParent, "RIGHT", -80, 60)
  end
  frame:Hide()
  frame:SetScript("OnShow", Workflow.Refresh)

  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(20, 20)
  icon:SetPoint("TOPLEFT", 10, -10)
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  title:SetText("Crafty Vendor Batch")

  -- The batch's recipe and craft count, under the title.
  subtitle = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  subtitle:SetPoint("TOPLEFT", 14, -36)
  subtitle:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
  subtitle:SetJustifyH("LEFT")
  subtitle:SetWordWrap(false)

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)

  summaryButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  summaryButton:SetSize(90, 22)
  summaryButton:SetPoint("BOTTOMLEFT", 10, 10)
  summaryButton:SetText("Summary")
  summaryButton:SetScript("OnClick", function()
    ns.Summary.Toggle()
  end)

  finishButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  finishButton:SetSize(120, 22)
  finishButton:SetPoint("BOTTOMRIGHT", -10, 10)
  finishButton:SetScript("OnClick", function()
    if ns.Batch.CurrentStepAll() then
      StaticPopup_Show("CRAFTYVENDOR_DISMISS_BATCH")
    else
      ns.Batch.Finish()
      Workflow.Hide()
    end
  end)
end

StaticPopupDialogs["CRAFTYVENDOR_DISMISS_BATCH"] = {
  text = "Dismiss this Crafty Vendor batch? Its steps aren't all done.",
  button1 = YES,
  button2 = NO,
  OnAccept = function()
    ns.Batch.Finish()
    Workflow.Hide()
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}

function Workflow.Show()
  if not frame then
    Create()
  end
  frame:Show()
  Workflow.Refresh()
end

function Workflow.Hide()
  if frame then
    frame:Hide()
  end
end

function Workflow.Toggle()
  if frame and frame:IsShown() then
    Workflow.Hide()
  else
    Workflow.Show()
  end
end

-- Anything that changes a button's state refreshes the panel (once per frame at most).
local refreshPending = false
local function RequestRefresh()
  if refreshPending or not frame or not frame:IsShown() then
    return
  end
  refreshPending = true
  C_Timer.After(0, function()
    refreshPending = false
    Workflow.Refresh()
  end)
end

ns.On("GET_ITEM_INFO_RECEIVED", RequestRefresh) -- a requested item name arrived

-- Starting and stopping a cast switches the craft button between Start crafting and Crafting...
local function OnPlayerCast(_, unit)
  if not ns.AnySecret(unit) and unit == "player" then
    RequestRefresh()
  end
end
for _, event in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_INTERRUPTED",
  "UNIT_SPELLCAST_FAILED" }) do
  ns.On(event, OnPlayerCast)
end

ns.Session.OnChanged = function()
  ns.Summary.Refresh()
end

ns.Batch.OnChanged = RequestRefresh
ns.Merchant.OnChanged = RequestRefresh
ns.Mail.OnChanged = RequestRefresh

-- An unfinished batch reopens its panel after a reload or login.
local shownAtLogin = false
ns.On("PLAYER_ENTERING_WORLD", function()
  if not shownAtLogin and ns.Batch.IsOpen() then
    shownAtLogin = true
    Workflow.Show()
  end
end)
