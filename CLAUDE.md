# Crafty Vendor

WoW: Forever addon: a flyout beside the auction house that finds recipes profitable to craft from AH materials
and sell to a vendor. The design is in `docs/spec.md`; Auctionator API findings are in
`docs/auctionator-integration.md`. Read both before adding features. `README.md` lists the known issues (bag space and
vendor item counts) with their likely causes.

- `Calc.lua`: pure profit maths (peak craft count, crafting intermediates, gold limit). No WoW API calls, so
  `tests/test_calc.lua` runs it under plain Lua
- `Core.lua`: saved settings, `ns.On(event, handler)` event dispatcher, `/cv` slash command, helpers shared by the
  windows (`ns.BACKDROP`, `ns.CreateScroll`)
- `Recipes.lua`: saves learned recipes while a profession window is open (`C_TradeSkillUI`); `GetKnown()` filters to
  professions the character still has. Each character's recipes, class and gold are also copied to
  `CraftyVendorDB.characters["Name-Realm"]` on login, profession read and logout, so the flyout can list other
  characters' recipes (same realm and faction, `owner` set on the row, grouped under a header per character in
  Flyout.lua BuildDisplay; a recipe known by two characters is listed for each). Those rows have no Buy button, have no gold limit
  (each character header shows its total within its gold, last-seen for alts, and the no-limit total underneath) and use only the alt's own recipes for intermediates
- `Prices.lua`: in-memory listing snapshot (captured from every `COMMODITY_SEARCH_RESULTS_UPDATED`) and the throttled
  search queue used by Refresh and Buy on AH. Auctionator's stored prices are deliberately not used: they hold only
  each item's lowest price, no listing depth (see docs/auctionator-integration.md)
- `Shopping.lua`: the temporary "CV: <recipe>" Auctionator shopping list and purchase tracking
  (hooks `C_AuctionHouse.ConfirmCommoditiesPurchase`, counts `COMMODITY_PURCHASE_SUCCEEDED`)
- `Bags.lua`: free slots, stack sizes (`C_Item.GetItemMaxStackSizeByID`), and bag space by **simulation**, never
  by formula: `Bags.Simulate` puts materials in the bags, makes every craft one at a time in order
  (intermediates deepest first, then the recipe), and returns the most slots ever in use. A plan
  (`Bags.PlanFor(r)` for flyout rows, `Batch.Plan(b)` for batches) lists the materials per final craft and each
  craft's reagents and output. This handles any mix: materials the final craft uses directly, shared
  materials, multi-output crafts, different stack sizes. Don't reintroduce stage formulas; they broke on
  Rough Dynamite. Rounds (`Batch.NextRound`) simulate from the real bag contents (so manual mail grabs and
  uneven collecting are handled) plus what the mail and vendor would add, crafting what the materials allow.
  `Batch.ReservedByOthers` simulates the batch's other recipes the same way and keeps their extra slots free.
  "Sell as I craft" caps the crafted items at ~10 slots. Convert at the mailbox only compares intermediates
  with the AH materials they are made from
- `Merchant.lua`: vendor prices and bundle sizes (`ns.db.vendorItems`), buying in stacks, selling an exact count.
  It doesn't credit the batch: Batch.lua reconciles bag counts against gold changes while a merchant is open
  (crafted item out + gold up = sale, vendor material in + gold down = purchase), so manual buys and sells count
- `Mail.lua`: taking a batch's attachments from the mailbox
- `Batch.lua`: the batch (`CraftyVendorCharDB.batches`: one entry per recipe in it, each with its own counts),
  step ticking from game events. A recipe joins on the first purchase from its shopping list (Shopping.lua),
  never on the Buy on AH click. Events are credited to the recipe whose button or list caused them.
  `Batch.FitToPurchases` shrinks a recipe to what was actually bought when its list is released
  (`Shopping.Release`) or the buy step is ticked by hand
- `Workflow.lua`: the movable "Crafty Vendor Batch" window (`/cv tasks`): steps, batch totals, Summary button
- `Session.lua`: per-character session totals (`CraftyVendorCharDB.session`), fed by `Batch.lua`; a fresh login or
  Reset moves the session to `CraftyVendorCharDB.history`
- `Summary.lua`: the "Crafty Vendor Summary" window (`/cv summary`), resizable: Session and Products tabs
- `Products.lua`: profit per finished product from batches, per character (`CraftyVendorCharDB.products`) and
  account (`CraftyVendorDB.products`); recorded when a batch is finished or dismissed
- Estimated amounts use `ns.ESTIMATE_COLOR` (light blue) so they never look like real spend or sales
- Money is formatted with `ns.Money` / `ns.UnitMoney` (Core.lua): coin icons, averages rounded to the copper
- `Flyout.lua`: the panel on the AH's right edge. Builds its frames on the first AH visit and only calculates while open
- `Options.lua`: the Crafty Vendor page in the game's Options window (all on/off settings, by section)
- `CraftyVendor.xml`: the side tab template (inherits `QuestLogTabButtonTemplate`, like AllTheThings' AH tab) and
  the table inset (the Blizzard pieces Auctionator's Shopping tab uses: `NineSlicePanelTemplate` with
  `InsetFrameTemplate` layout and the `auctionhouse-background-index` atlas)
- `CraftyVendor.toc`: addon manifest. Any new `.lua`/`.xml` file must be listed here

On/off settings live in `Flyout.OPTIONS`; their defaults are in `ns.DEFAULTS`. Each has a `section` (where it
goes on the Options page, `Options.lua`, registered with `Settings.RegisterCanvasLayoutCategory` on PLAYER_LOGIN)
and a `/cv <command>`. Those with `ah = true` also show in the flyout's Options popup, which has an "All
options..." button to the page. `Flyout.SetOption` keeps both in step.

## AH side tab bar

The flyout opens from a tab on `AuctionHouseFrameTabSideBar`, a frame shared with AllTheThings (whichever addon
gets there first creates it). Protocol, copied from ATT's `src/UI/Windows/Auctions.lua`: `bar.Tabs` lists the tabs,
`bar.selTab` is the open tab's index (0 = none). Opening a window calls the open tab's `OnMouseUp` script to close it,
sets `selTab`, and anchors the bar to the window's right edge; closing puts the bar back on the AH's right edge.
ATT assumes it is tab 1, so Crafty Vendor adds its tab a frame after `AUCTION_HOUSE_SHOW`. Match ATT's window look:
tooltip background/border, black at full alpha, white border.

## Platform notes

- Forever is `## Interface: 16001` and has the **modern** `C_AuctionHouse` API with commodities: partial
  quantities can be bought, and unit prices are exact copper. Check Forever behaviour in the installed `_forever_`
  client and its addons, never in Classic Era sources.
- Only call Auctionator through `Auctionator.API.v1.*` with `ns.CALLER_ID`. Anything else is internal and may
  break; if unavoidable, guard it and note it in `docs/auctionator-integration.md`.
- Nothing calculates until the flyout is opened. Keep login and AH-open cost near zero.
- Forever can hide event values in combat ("secret" values). Check event arguments with `ns.AnySecret(...)`
  before comparing them.
- No automatic actions: everything that buys, sells, takes mail or crafts starts from a button click (selling
  interrupts crafting, and the player wants to click between steps).
- Merchant buying/selling and mail taking go one action at a time on a short timer, started by a button click.
  If the game blocks a step (`ADDON_ACTION_BLOCKED`), stop and ask the player to click again.

## Saved settings

`CraftyVendorDB` (account) and `CraftyVendorCharDB` (per character). Never rename them, the addon folder or the
`.toc`: players would lose their settings. New options only need a default in `ns.DEFAULTS` / `ns.CHAR_DEFAULTS`.

## Workflow

**Never deploy, commit or push without the user's explicit permission for that specific change.**
Make the edits, say what changed, and ask before each of these steps.

Deploy (only when asked): `powershell -NoProfile -ExecutionPolicy Bypass -File .\deploy.ps1` copies the `.toc` and
the files it lists to the `_forever_` client's AddOns folder (the default path is in the script; override it with
`-AddOnsPath`).
Then `/reload` in game, or restart WoW if the `.toc` changed or files were added.
