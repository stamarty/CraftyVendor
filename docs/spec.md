# Crafty Vendor: WoW Forever Vendor Profit Flyout (Spec)

Addon name: **Crafty Vendor**

> The original design, kept for background. The addon has since gained intermediates, rounds, other characters'
> recipes, multi-recipe batches and an options page. Where this and the code differ, trust the code and the
> [README](../README.md).

## Goal
A collapsible flyout beside the Auction House window that shows which known profession recipes are profitable when materials are bought on the auction house (AH) and the crafted items are sold to a vendor. It recommends the exact number of crafts to buy for, and never recommends a purchase that does not increase total profit.

## Platform
- World of Warcraft: Forever (official client, launched 2026-11-04).
- Requires Auctionator (Forever build, confirmed by user).
- Lua addon with a .toc file. Target the Forever client's interface version (confirm the number in the client).

## Inputs
Per recipe (read from the game's profession APIs for recipes the character knows):
- Output items: item ID, quantity per craft, vendor sell price per item (read from the game).
- AH materials: item ID, quantity per craft.
- Vendor materials: item ID, quantity per craft, fixed vendor buy price (read from the game).

User settings:
- Minimum total profit (copper). Recipes whose peak profit is below this are hidden.
- Optional: manual price override for any AH material not visible in Auctionator.

## Calculation
Let n = number of crafts.

- Revenue(n) = n × (sum of vendor sell value of outputs).
- Vendor cost(n) = n × (sum of vendor material costs).
- AH cost(n) = for each AH material i, the sum of the cheapest (n × q_i) listings for that item, read from the current listing snapshot.
- Profit(n) = Revenue(n) − Vendor cost(n) − AH cost(n).
- Marginal profit of craft n+1 = Profit(n+1) − Profit(n).

Peak rule: buy craft n+1 only if its marginal profit is strictly greater than 0. Since listings are sorted cheapest first, marginal cost never decreases, so profit is concave and the first non-positive marginal craft marks the peak. Stop there.

Output per recipe:
- Peak craft count (n*), total profit at n*, profit per craft.
- Per-material quantities to buy at n*, average unit price, total cost.
- Vendor materials to buy at n*, with quantities and total cost.
- Hidden if profit(n*) < minimum total profit, or if n* = 0.

Listing exhaustion: if the snapshot runs out of listings for a material before the peak, the peak is capped at the last fully supplied craft and the recipe is marked "limited by supply".

## Behaviour
- Calculation runs only when the flyout is opened, never in the background.
- The list uses the listing snapshot already in memory. If none exists, the flyout shows "Open search to load prices" and does nothing else.
- Clicking a recipe:
  1. Forces a fresh search for that recipe's AH materials (via Auctionator).
  2. Waits for the search result, then recalculates the peak with the new listings.
  3. Creates a temporary Auctionator shopping list named "CV: <recipe name>" with the materials at the peak quantities.
  4. Highlights the listings to buy, through Auctionator's own shopping UI.
- The temporary list is deleted once its purchase is complete, or when the flyout is closed or the recipe is changed, whichever comes first. If the user has edited the list, keep it and rename it instead.
- Vendor materials are listed separately; no AH action is taken for them.

## UI
- Collapsible panel attached to the right edge of the AH window. Open/close button on its edge. Remembers its state.
- Top: quantity override (optional), minimum total profit, and a refresh button (forces rescan of all visible recipes).
- Recipe list sorted by total profit at peak, highest first. Each row: recipe name, peak craft count, total profit, profit per craft.
- Expanded row: materials with quantity, average price, total; vendor materials; "Buy on AH" button.
- Colour: profit in green, nothing shown in red only for the hidden-threshold explanation.

## Auctionator integration (to verify before coding)
1. Whether Auctionator exposes its current search listings (item, buyout price, quantity available) to other addons. If not, the addon must run its own search and read the results from the AH API.
2. Whether Auctionator's API can create a shopping list and start a search for it from another addon.
3. Whether Auctionator's stored price database (full scan) is enough for a fallback. It likely only stores summary prices, not listing depth.

## Task list (per purchase)
After an AH purchase is made from the flyout, the addon creates a task list for that batch:
1. Pick up items from the mailbox (show item names and quantities bought).
2. Go to the vendor and buy vendor materials (show quantities and cost). Skip if the recipe has none.
3. Craft N crafts (show target count and progress as crafts complete).
4. Sell the crafted items to the vendor (show quantity and expected revenue).

Each step ticks off when its event is seen (mail received, vendor purchase, craft completed, vendor sale). The user can also tick a step manually. A batch is closed when step 4 is done or when the user dismisses it. Unfinished batches stay open across reloads.

## Session tracking
- A session starts on the first flyout purchase after login or after the user presses "Reset session".
- The addon counts crafts completed in the session, per recipe and in total.
- Profit for the session = vendor revenue actually received − actual spend on AH and vendor materials. Actual spend is taken from purchases and mail, not from the estimate. The estimate is shown alongside for comparison.
- Shown in a small section at the top of the flyout, with a per-recipe breakdown when expanded.
- "Reset session" button: clears the session counters and spend totals. It asks for confirmation first, and the session summary is kept in the history until the user clears it.
- "Summary" button: opens a summary of the current session with:
  - Gold spent on auction house materials, with per-item totals.
  - Gold spent at the vendor on vendor materials, with per-item totals.
  - Total spend (auction house + vendor).
  - Crafts made, per recipe and in total.
  - Vendor revenue received.
  - Total profit = vendor revenue − total spend.
- Gold amounts are shown as gold, silver and copper, matching the Auctionator display.

## Blizzard constraints
- AH searches are rate-limited; the addon must queue searches and show a waiting state.
- AH actions only work while the AH window is open. The flyout hides when it closes.

## Edge cases
- Item not found in Auctionator: treat AH material as unavailable, hide recipe, show reason.
- Two outputs: revenue is the sum of their vendor values, both shown.
- Recipe output with zero vendor value: hidden with reason "no vendor price".
- Character learns a new recipe: picked up on next open.
- Recipes are shown only if the character knows them. Unknown recipes are never listed.
- Each recipe uses each item in one slot only, so quantities are never combined.

## Acceptance criteria
1. Using the listings in the screenshot (24 at 205c, 8 at 211c, 71 at 212c, 34 at 213c, 1 at 225c, 10 at 250c, 18 at 350c) and a 250c vendor revenue per craft with a 36c Hot Spice: the peak is 137 crafts with 416c total profit.
2. Setting minimum profit to 500c hides that recipe.
3. Break-even listings are never included in the peak.
4. The flyout does nothing until opened.
5. Clicking a recipe forces a search and creates one temporary shopping list, which is removed once the purchase completes or the flyout closes.
6. Recipes the character has not learned never appear, across all professions.
7. After buying 137 tails and completing the batch, the session shows 137 crafts made and profit equal to vendor revenue minus actual spend.

7a. The Reset session button asks for confirmation, clears the counters, and keeps the previous summary in history.
7b. The Summary button shows AH spend, vendor spend, total spend, crafts made, vendor revenue, and total profit, all matching the purchases and sales actually made.

## Open questions for the user
- None outstanding in the spec. The Claude Code session should verify the Auctionator integration points before coding.
