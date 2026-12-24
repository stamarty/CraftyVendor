-- Options.lua: the Crafty Vendor page in the game's Options window (Esc > Options > AddOns > Crafty Vendor).
-- It lists every on/off setting from Flyout.OPTIONS, grouped by where it matters, each with its explanation
-- under it. The flyout's Options popup keeps only the ones used while searching, plus a link here.

local _, ns = ...

local Options = {}
ns.Options = Options

local page = CreateFrame("Frame")
page.name = "Crafty Vendor"
page:Hide()

local category
local checks = {}

-- Groups, in order, and which settings go in each (by Flyout.OPTIONS section).
local SECTIONS = {
  { key = "search", title = "Auction house search" },
  { key = "batch", title = "Batch window" },
}

local function Build()
  -- Everything sits in a scrolling area: the list is taller than the Options window.
  local scroll = CreateFrame("ScrollFrame", "CraftyVendorOptionsScroll", page, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -4)
  scroll:SetPoint("BOTTOMRIGHT", -28, 4)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(640, 10)
  scroll:SetScrollChild(content)

  local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("Crafty Vendor")
  local intro = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  intro:SetWidth(600)
  intro:SetJustifyH("LEFT")
  intro:SetText("Changes apply straight away. Each setting can also be switched with the /cv command shown beside it.")

  local y = -70
  for _, section in ipairs(SECTIONS) do
    local heading = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    heading:SetPoint("TOPLEFT", 16, y)
    heading:SetText(section.title)
    y = y - 24
    for _, option in ipairs(ns.Flyout.OPTIONS) do
      if option.section == section.key then
        local check = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
        check:SetSize(26, 26)
        check:SetPoint("TOPLEFT", 20, y)
        check.key = option.key
        local label = check:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        label:SetPoint("LEFT", check, "RIGHT", 4, 0)
        label:SetText(option.label .. "  |cff808080/cv " .. option.command .. "|r")
        local tip = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        tip:SetPoint("TOPLEFT", check, "BOTTOMLEFT", 30, 2)
        tip:SetWidth(560)
        tip:SetJustifyH("LEFT")
        tip:SetTextColor(0.75, 0.75, 0.75)
        tip:SetText(option.tip)
        check:SetScript("OnClick", function(self)
          ns.Flyout.SetOption(self.key, self:GetChecked() and true or false)
        end)
        checks[#checks + 1] = check
        -- The text may not be measurable before the page is drawn: estimate ~95 characters a line too.
        local estimate = math.ceil(#option.tip / 95) * 13
        y = y - 30 - math.max(estimate, tip:GetStringHeight() or 0)
      end
    end
    y = y - 10
  end
  content:SetHeight(-y + 10)
end

-- Ticks the boxes to match the settings (called when the page opens and whenever a setting changes).
function Options.Refresh()
  for _, check in ipairs(checks) do
    check:SetChecked(ns.db[check.key] and true or false)
  end
end

page:SetScript("OnShow", function(self)
  if not self.built then
    self.built = true
    Build()
  end
  Options.Refresh()
end)

-- Opens the page. Returns false if the game's Options window couldn't be opened.
function Options.Open()
  if category and Settings and Settings.OpenToCategory and category.GetID then
    local ok, id = pcall(category.GetID, category)
    if ok and pcall(Settings.OpenToCategory, id) then
      return true
    end
  end
  if InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(page)
    InterfaceOptionsFrame_OpenToCategory(page) -- the old frame needs a second call to scroll to it
    return true
  end
  ns.Print("couldn't open the Options window. Press Esc, then Options > AddOns > Crafty Vendor.")
  return false
end

ns.On("PLAYER_LOGIN", function()
  if category then
    return
  end
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local ok, registered = pcall(Settings.RegisterCanvasLayoutCategory, page, page.name)
    if ok and registered then
      category = registered
      pcall(Settings.RegisterAddOnCategory, category)
    end
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(page)
  end
end)
