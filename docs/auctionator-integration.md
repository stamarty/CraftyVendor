# Auctionator integration findings

Checked on 2026-11-25 against Auctionator **version 354**, installed in
`_forever_\Interface\AddOns\Auctionator`. These answer the three questions in the spec's
"Auctionator integration" section.

## Which AH code Auctionator runs on Forever

Forever runs Auctionator's **modern AH** code (`Source_ModernAH`): `Source/Constants/Main.lua` counts
`WOW_PROJECT_CAMELOT` as retail and sets `IsForever` for builds 16000-19999. Forever has retail's `C_AuctionHouse`
API, including commodities, with a few Forever-specific branches:

- **Partial buying:** commodities are bought by quantity across listings
  (`C_AuctionHouse.StartCommoditiesPurchase(itemID, quantity)` then `ConfirmCommoditiesPurchase`), so the
  spec's "cheapest n × q units" model is exact. `Calc.lua` needs no stack handling.
- **Copper prices:** Forever keeps exact copper unit prices (`Tabs/Buying/Commodity/Mixins/Main.lua`), where
  retail rounds to the silver. Prices like 205c are real.
- **Faction AH:** Auctionator's price database key is realm + faction on Forever (`Variables/Main.lua`).
- `Source_Forever/Constants.lua` only overrides auction durations (2/8/24 h). It doesn't switch to the legacy AH.

## 1. Does Auctionator expose its current search listings?

**No, not through the supported API.** The public API (`Source/API/v1/README.md`) only offers summary prices.
Search results travel on Auctionator's internal `EventBus`, which its README says is unsupported and may break.

**Decision:** Crafty Vendor reads the listings itself after a search, using
`C_AuctionHouse.GetNumCommoditySearchResults(itemID)` / `GetCommoditySearchResultInfo(itemID, index)` (the same
calls Auctionator's own commodity buy view uses). Searches go through a queue that respects the AH throttle
(`AUCTION_HOUSE_THROTTLED_SYSTEM_READY`), with `COMMODITY_SEARCH_RESULTS_UPDATED` marking a result as ready.

## 2. Can another addon create a shopping list and start its search?

**Yes.** Supported calls:

| Call | Notes |
| --- | --- |
| `Auctionator.API.v1.CreateShoppingList(callerID, name, searchStrings)` | Replaces a list of the same name; starts searching if the AH is open |
| `Auctionator.API.v1.GetShoppingListItems(callerID, name)` | Lets us detect if the user edited the list |
| `Auctionator.API.v1.DeleteShoppingListItem` / `AlterShoppingListItem` | Item-level edits |
| `Auctionator.API.v1.ConvertToSearchString(callerID, term)` | Builds a term with `isExact = true` and `quantity` |
| `Auctionator.API.v1.MultiSearch` / `MultiSearchExact` / `MultiSearchAdvanced` | Search without a named list; AH must be open |

**Gaps:** there is no supported call to delete or rename a whole shopping list, and no supported "purchase
complete" event. `Shopping.lua` uses Auctionator internals for these, each wrapped in `pcall` so a change in
Auctionator only leaves the list in place: `Auctionator.Shopping.ListManager:Delete(name)`,
`ListManager:GetUnusedName(prefix)` and `ListManager:GetByName(name):Rename(newName)`. It also clicks
`AuctionatorTabs_Shopping` (as Auctionator's own `MultiSearch` does) so the new list opens in the Shopping tab. Purchase completion has to be detected from
our own bookkeeping (`COMMODITY_PURCHASE_SUCCEEDED` / `COMMODITY_PURCHASE_FAILED`, then mail).

## Telling vendor materials from AH materials

The game has no API that says whether a vendor sells an item, and its buy price is only known at a merchant.
Crafty Vendor remembers prices and bundle sizes it sees at merchants itself (`Merchant.lua`), and falls back to
`Auctionator.API.v1.GetVendorPriceByItemID`, which reads Auctionator's cache of prices seen at
merchants. A material with a price from either counts as a vendor material; anything else is bought on the AH.
So the player must visit each vendor material's merchant once; until then that material
shows as "no prices loaded" (or gets searched on the AH).

## Everything the public API offers (checked 2026-11-27, Auctionator 354)

| Function | Gives |
| --- | --- |
| `GetAuctionPriceByItemID` / `ByItemLink` | Last seen **lowest** price (one number) |
| `GetAuctionAgeByItemID` / `ByItemLink` | Days since that price was seen |
| `IsAuctionDataExactByItemID` / `ByItemLink` | Whether a price exists for the exact item (not just its base item) |
| `GetVendorPriceByItemID` / `ByItemLink` | Price seen at a merchant (per item) |
| `GetDisenchantPriceByItemID` / `ByItemLink` | Estimated disenchant value |
| `RegisterForDBUpdate` | Callback when its price database changes (scan finished) |
| `MultiSearch`, `MultiSearchExact`, `MultiSearchAdvanced` | Start a search in its Shopping tab |
| `CreateShoppingList`, `GetShoppingListItems`, `DeleteShoppingListItem`, `AlterShoppingListItem`, `ConvertToSearchString`, `ConvertFromSearchString` | Shopping lists |

Nothing in the API returns listings (price ladders). Auctionator doesn't store them either: its price database
keeps, per item and day, only the lowest price (`m`, plus the day's low `l` and high `h` of that lowest price) and
the most units seen on sale (`a`). A full scan in summary mode only reads each item's lowest price and total
quantity. Listing depth exists only in a live search's results, which Crafty Vendor reads itself.

## 3. Is Auctionator's price database enough as a fallback?

**Only for a rough estimate.** `GetAuctionPriceByItemID` returns one summary price per item (the last scanned
minimum), with no listing depth. It can't give a peak craft count, so it is only useful for a "maybe
profitable, click to scan" hint when no snapshot exists.
