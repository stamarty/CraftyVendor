-- Recipes.lua: saves the character's learned recipes whenever one of their profession windows is open.
-- The game only gives recipe details while a profession is open, so the flyout works from this saved copy.

local _, ns = ...

local Recipes = {}
ns.Recipes = Recipes

-- True when the open profession window shows this character's own profession
-- (not a linked, guild or NPC crafting view).
local function IsOwnProfession()
  local ui = C_TradeSkillUI
  if ui.IsTradeSkillLinked and ui.IsTradeSkillLinked() then return false end
  if ui.IsTradeSkillGuild and ui.IsTradeSkillGuild() then return false end
  if ui.IsNPCCrafting and ui.IsNPCCrafting() then return false end
  if ui.IsRuneforging and ui.IsRuneforging() then return false end
  return true
end

-- Reads every learned recipe of the open profession and replaces that profession's saved recipes.
function Recipes.ReadOpenProfession()
  if not IsOwnProfession() then
    return
  end
  local profession = C_TradeSkillUI.GetBaseProfessionInfo()
  if not profession or not profession.professionID or profession.professionID == 0 then
    return
  end
  local recipeIDs = C_TradeSkillUI.GetAllRecipeIDs()
  if not recipeIDs or #recipeIDs == 0 then
    return -- list not loaded yet; a later TRADE_SKILL_LIST_UPDATE retries
  end

  local saved = ns.charDB.recipes
  for recipeID, recipe in pairs(saved) do
    if recipe.professionID == profession.professionID then
      saved[recipeID] = nil
    end
  end

  for _, recipeID in ipairs(recipeIDs) do
    local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
    if info and info.learned and not info.isDummyRecipe and not info.isGatheringRecipe
        and not info.isRecraft and not info.isSalvageRecipe then
      local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
      if schematic then
        local reagents = {}
        for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
          local first = slot.reagents and slot.reagents[1]
          if slot.reagentType == Enum.CraftingReagentType.Basic and first and first.itemID then
            reagents[#reagents + 1] = { itemID = first.itemID, quantity = slot.quantityRequired }
            ns.ItemName(first.itemID) -- save the name (or ask the server for it) while we're here
          end
        end
        if schematic.outputItemID then
          ns.ItemName(schematic.outputItemID)
        end
        -- Crafting station and other requirements, e.g. "Cooking Fire".
        local requirements = {}
        if C_TradeSkillUI.GetRecipeRequirements then
          local ok, list = pcall(C_TradeSkillUI.GetRecipeRequirements, recipeID)
          if ok and type(list) == "table" then
            for _, requirement in ipairs(list) do
              if requirement.name then
                requirements[#requirements + 1] = requirement.name
              end
            end
          end
        end
        saved[recipeID] = {
          name = info.name,
          requirements = requirements,
          professionID = profession.professionID,
          professionName = profession.professionName,
          outputItemID = schematic.outputItemID, -- nil for recipes with no item (e.g. enchants)
          outputQuantity = schematic.quantityMin or 1,
          reagents = reagents,
        }
      end
    end
  end
  Recipes.SaveCharacter()
end

-- Other characters ------------------------------------------------------------------------------------
-- Every character's recipes are also kept account-wide (ns.db.characters), so a character parked at the
-- auction house can see what the others could craft for profit. A character's entry is refreshed each time it
-- logs in, so each one only needs to log in once with Crafty Vendor (and open its profession windows once).

local function MyKey()
  return UnitName("player") .. "-" .. GetRealmName()
end

-- The professions this character has now: { [professionID or name] = true }.
local function CurrentProfessions()
  local known = {}
  local professions = { GetProfessions() }
  for i = 1, 6 do
    if professions[i] then
      local name, _, _, _, _, _, skillLine = GetProfessionInfo(professions[i])
      if skillLine then known[skillLine] = true end
      if name then known[name] = true end
    end
  end
  return known
end

local function HasProfession(professions, recipe)
  return professions[recipe.professionID] or professions[recipe.professionName]
end

-- Copies this character's recipes (only professions it still has), gold and details into ns.db.characters.
function Recipes.SaveCharacter()
  local professions = CurrentProfessions()
  if not next(professions) and next(ns.charDB.recipes) then
    return -- profession info not loaded yet; a later event saves it
  end
  local recipes = {}
  for recipeID, recipe in pairs(ns.charDB.recipes) do
    if HasProfession(professions, recipe) then
      recipes[recipeID] = recipe
    end
  end
  local _, class = UnitClass("player")
  ns.db.characters[MyKey()] = {
    name = UnitName("player"),
    realm = GetRealmName(),
    faction = UnitFactionGroup("player"),
    class = class,
    money = GetMoney(),
    recipes = recipes,
    updated = time(),
  }
end

-- A character's name in its class colour.
function Recipes.ColoredName(character)
  local color = character.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[character.class]
  if color and color.colorStr then
    return "|c" .. color.colorStr .. character.name .. "|r"
  end
  return character.name
end

-- Forgets a character (by name, any realm). Returns how many were removed.
function Recipes.Forget(name)
  local removed = 0
  for key, character in pairs(ns.db.characters) do
    if character.name and character.name:lower() == name:lower() and key ~= MyKey() then
      ns.db.characters[key] = nil
      removed = removed + 1
    end
  end
  return removed
end

-- Known recipes as { { id = recipeID, recipe = ..., owner = <character entry or nil> }, ... }.
-- owner is nil for this character's own recipes. With the "Other characters' recipes" option on, also the
-- recipes of the account's other characters on this realm and faction (they share this auction house).
-- A recipe two characters know is listed for each, so their totals can be compared.
function Recipes.GetKnown()
  local professions = CurrentProfessions()
  local list = {}
  for recipeID, recipe in pairs(ns.charDB.recipes) do
    if HasProfession(professions, recipe) then
      list[#list + 1] = { id = recipeID, recipe = recipe }
    end
  end
  if not ns.db.showAlts then
    return list
  end

  local me, realm, faction = MyKey(), GetRealmName(), UnitFactionGroup("player")
  local keys = {}
  for key, character in pairs(ns.db.characters) do
    if key ~= me and character.realm == realm and character.faction == faction then
      keys[#keys + 1] = key
    end
  end
  table.sort(keys)
  for _, key in ipairs(keys) do
    local character = ns.db.characters[key]
    character.key = key
    for recipeID, recipe in pairs(character.recipes or {}) do
      list[#list + 1] = { id = recipeID, recipe = recipe, owner = character }
    end
  end
  return list
end

ns.On("PLAYER_ENTERING_WORLD", function()
  C_Timer.After(3, Recipes.SaveCharacter) -- profession info can arrive a moment after login
end)
ns.On("SKILL_LINES_CHANGED", function()
  Recipes.SaveCharacter()
end)
ns.On("PLAYER_MONEY", function()
  local entry = ns.db.characters[MyKey()]
  if entry then
    entry.money = GetMoney()
  end
end)
ns.On("PLAYER_LOGOUT", function()
  Recipes.SaveCharacter()
end)

-- The recipe list fills in over several events while the window opens, so read once it settles.
local readPending = false
local function ScheduleRead()
  if readPending then
    return
  end
  readPending = true
  C_Timer.After(1, function()
    readPending = false
    if C_TradeSkillUI.IsTradeSkillReady and not C_TradeSkillUI.IsTradeSkillReady() then
      ScheduleRead()
      return
    end
    Recipes.ReadOpenProfession()
  end)
end

ns.On("TRADE_SKILL_SHOW", ScheduleRead)
ns.On("TRADE_SKILL_LIST_UPDATE", ScheduleRead)
ns.On("TRADE_SKILL_DATA_SOURCE_CHANGED", ScheduleRead)
