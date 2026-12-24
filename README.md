# Crafty Vendor

A World of Warcraft: Forever addon that answers one question: **which of my recipes can I craft from auction house
materials and sell to a vendor for a profit, and exactly how many should I make?** It then walks you through doing
it: buy, collect the mail, buy vendor materials, craft, sell, and see what you really earned.

> **Status:** version 0.1.0, playable and used day to day, with some [known issues](#known-issues). The two that
> matter most are the bag space calculation and the number of vendor items bought.

**Contents:** [How to think about it](#how-to-think-about-it) · [Install](#install) · [First-time setup](#first-time-setup) ·
[Quick start](#quick-start) · [The flyout](#the-flyout) · [The Batch window](#the-batch-window) ·
[The Summary window](#the-summary-window) · [Options](#options) · [Commands](#commands) · [Known issues](#known-issues) ·
[Planned feature](#planned-feature-a-profit-vs-spend-slider) · [For developers](#for-developers)

## How to think about it

**The vendor is the buyer.** A vendor pays a fixed price and never runs out of gold. There is no waiting for a
buyer, no undercutting and no deposit. If materials cost less than the vendor pays for the result, the profit is
certain. The only thing that changes is the price of materials.

**Each extra craft costs more than the last.** The cheapest listings go first, so craft 1 might cost 180c, craft
100 might cost 230c and craft 150 might cost more than the vendor pays. Crafty Vendor adds crafts one at a time for
as long as the next one still makes money, then stops. That is the **peak**: the count with the highest total
profit. Buying past it loses money and stopping short leaves money behind. It never includes a craft that only
breaks even.

**The number that matters is total profit**, not profit per craft. A recipe earning 3c each over 400 crafts beats
one earning 50c each over 5. The list is sorted by total profit.

**Prices go stale.** The list is worked out from the last search. **Buy on AH** searches again first, so the
amounts to buy always come from fresh listings.

**A batch is a loop, not a line.** Bags are smaller than the mailbox. A big batch is worked in **rounds**: collect
what fits, craft it, sell it, collect the next lot. The mail is the warehouse.

**It never acts on its own.** Everything that buys, sells, takes mail or crafts starts with a button click. This is
deliberate: the game restricts automation, and selling interrupts crafting.

**Blue is an estimate.** Estimated profit is shown in light blue. Everything else in the totals is money actually
paid or received.

### What it doesn't do

- It doesn't look at selling on the auction house, disenchanting or any resale. Vendor price only.
- It doesn't count your time, or the auction house cut (you never sell there).
- It doesn't value materials you already own. It plans as if you buy everything.
- Recipes with no item output (enchants) or no vendor price are left out.

## Install

You need World of Warcraft: Forever and [Auctionator](https://www.curseforge.com/wow/addons/auctionator).
AllTheThings is optional; the two share the auction house's side tab bar.

Copy the `.toc`, `.xml` and `.lua` files into a folder called `CraftyVendor`:

```
World of Warcraft\_forever_\Interface\AddOns\CraftyVendor\CraftyVendor.toc
```

Or let `deploy.ps1` copy them. It **replaces** any `CraftyVendor` folder already there:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\deploy.ps1 -AddOnsPath "C:\Path\To\World of Warcraft\_forever_\Interface\AddOns"
```

## First-time setup

Do these once per character:

1. **Open each profession window.** The game only shares recipe details while the window is open, so this is when
   Crafty Vendor saves them. Open it again after learning new recipes.
2. **Visit the vendors that sell your materials** (thread, spices, vials, flux...). Crafty Vendor remembers prices and
   bundle sizes. Until it has seen a vendor sell an item, it assumes the item comes from the auction house. Prices
   Auctionator already remembers are used too, but those have no bundle size.
3. **For your other characters:** log in to each one once and open its professions, so their recipes can be listed.

## Quick start

1. At the auction house, click the **coin tab** on the window's right edge.
2. Press **Refresh** and wait for the search to finish.
3. Click the top recipe to see what it needs, then press **Buy on AH**.
4. Buy what is on the Auctionator shopping list that opens, up to the quantity shown.
5. Close the auction house and follow the **Crafty Vendor Batch** window from top to bottom.

## The flyout

The panel beside the auction house. It calculates only while it is open.

| Part | What it does |
| --- | --- |
| **Refresh** | Searches for the materials of every recipe that could make money. Searches you run yourself, in Auctionator or the default window, update the prices too |
| **Options** | The three settings used while searching, and **All options...** for the rest |
| **Min profit** | Hides recipes whose total profit is lower. Type `416`, `4s 16c` or `1g 20s`; a plain number is copper |
| **Max crafts** | Never recommends more than this many of one recipe. Empty means no limit |
| **Recipe list** | Crafts, total profit and average profit per craft, best total first |
| **Your gold** | What the gold limit is working with |
| **Hidden recipes** | With that option on: how many recipes are hidden, with the reasons on hover |

### Recipe details

Click a recipe to open it. You see what to buy on the auction house (with average prices), what to buy from a vendor,
what to craft first, what it sells for, and the spend and profit. Notes underneath explain any limit:

- **Limited by the gold you have:** more would be profitable, but you can't afford it.
- **Limited by supply:** the listings ran out before the profit did.
- **Stopped at the N craft limit:** your Max crafts setting (or the built-in limit of 5000).
- **Rounded down so vendor items are bought in whole bundles:** see *No leftover vendor items* below.
- **Bag space:** the slots the whole batch needs, how many are free, and about how many rounds that means.

### Intermediate crafts

With **Craft intermediates** on, materials you can make yourself (bolts from cloth) are priced both ways, unit by
unit, and the cheaper way wins. One plan can buy some bolts and craft the rest. It looks up to three levels deep.

### Your other characters

Recipes known by your other characters on the same realm and faction are listed under a line for each character.
Your current character comes first, already open; click the others to open them.

- Each line shows two totals: what the recipes make **within that character's gold** (as of their last login), and
  underneath in brackets with **no gold limit**. Characters are sorted by the second one.
- A recipe in **blue** earns more on that character than on another who also knows it, usually because only they can
  make an intermediate.
- These recipes have no Buy button. Log in to that character to buy and craft.
- Totals add up each recipe's best profit. Recipes that use the same materials can't all reach theirs.
- `/cv forget <name>` removes a deleted character.

### Buy on AH

Searches that recipe's materials again, recalculates, and opens a temporary Auctionator shopping list called
"CV: *recipe*" with the quantities to buy. The list is deleted once everything on it is bought, when you buy for
another recipe, or when you close the flyout or auction house. If you edited it, it is kept and renamed instead.

Opening the list changes nothing else. The recipe joins the batch with your **first purchase** from the list.

## The Batch window

Shows the steps for what you bought. It opens by itself, can be dragged anywhere, and survives a reload or logout.
`/cv tasks` shows or hides it. Steps tick themselves off, and every button works whenever you're in the right
place, whatever the order. The check box beside a step ticks it by hand.

1. **Buy materials on the auction house.** Counts your purchases. If you buy less than planned (say 100 of 1180), the
   batch shrinks to what you bought once the shopping list closes or you tick this step by hand.
2. **Collect them from the mailbox.** **Collect** takes only this batch's items, and never cash on delivery mail.
   With *Work in rounds* on, it takes only what should fit in your bags with everything you'll craft from it.
3. **Buy from a vendor**, if the recipe needs it. **Buy** gets enough for the materials collected so far. The line
   beside it says what that click will cost.
4. **Go to a crafting station**, if the recipe needs one. Ticks off when you open the profession window there.
5. **Craft.** One row per item, in order. The button opens the profession, then becomes **Start crafting**, which makes
   as many as your materials allow. **Need materials** means there are none in your bags for that row yet.
6. **Sell to a vendor.** Sells exactly what this batch made. Any you already had stay in your bags. You can sell
   part-way through crafting. Selling part of a stack needs one free slot.

**Finish batch** closes it and records the result. Before every step is done the button says **Dismiss batch**, which
also records what happened so far.

**The bell.** Two seconds after crafting stops for any reason, the auction house bell rings, WoW flashes on the
taskbar and chat says why. It is there so you can look away while a long run crafts.

**Several recipes at once.** Buy for another recipe while a batch is open and it joins the same batch, with its own
counts and buttons. Each recipe tries to leave bag room for what the others have collected but not crafted.

**Working by hand is fine.** Counts come from your bags and gold, not from the buttons. Mail you take yourself, crafts
started from the profession window, and things you buy or sell by hand at a merchant are counted.

### Working in rounds

Repeat steps 2 to 6 until the mail is empty. Two options change how big a round is:

- **Convert at the mailbox:** when an intermediate packs tighter than its materials (a slot of 20 bolts holds 40
  cloth) and needs no station, you collect cloth, make bolts at the mailbox, and collect again before leaving.
- **Sell as I craft:** keeps room for only about 10 slots of finished items, because you sell as you go. Use it when a
  vendor is close to where you craft.

## The Summary window

Open it with **Summary** on the Batch window or `/cv summary`. It can be moved and resized.

- **Session** covers everything since you logged in (a `/reload` doesn't end it): spend per item on the auction house
  and at vendors, crafts made, vendor sales, real profit, and the estimate for comparison. **Reset session** starts a
  new one. The arrows page through up to 50 earlier sessions, and **Clear history** deletes those.
- **Products** shows profit per finished product, for this character or all of them. The open batch is included live.

Only purchases, crafts and sales that belong to a batch are counted. Unrelated shopping and vendoring isn't.

## Options

Press Esc, then **Options > AddOns > Crafty Vendor**, or type `/cv options`. Changes apply straight away. The three
marked * are also under **Options** on the flyout.

| Option | Default | Command | What it does |
| --- | --- | --- | --- |
| Limit to my gold * | on | `/cv gold` | Never recommends spending more than this character has |
| My other characters' recipes * | on | `/cv alts` | Also lists recipes your other characters know |
| Craft intermediates * | on | `/cv intermediates` | Makes materials yourself when that is cheaper than buying them |
| No leftover vendor items | on | `/cv bundles` | Lowers the craft count so vendor bundles (spices in 5s) are used up exactly |
| Show bag space needed | on | `/cv bagspace` | Shows the bag slots a batch needs in the recipe's details |
| Show hidden recipes line | off | `/cv hidden` | Shows how many recipes are hidden, and why |
| Work in rounds | on | `/cv rounds` | Collects only what fits, a round at a time |
| Convert at the mailbox | on | `/cv convert` | Makes tighter-packing intermediates at the mailbox between collects |
| Sell as I craft | off | `/cv sellascraft` | Keeps less room for finished items, for bigger rounds |
| Sound when crafting stops | on | `/cv sound` | Rings the bell, even with sound effects off |

## Commands

| Command | What it does |
| --- | --- |
| `/cv` | Lists the commands and current settings |
| `/cv tasks` | Shows or hides the Batch window |
| `/cv summary` | Shows or hides the Summary window |
| `/cv options` | Opens the options page |
| `/cv forget <name>` | Stops listing a deleted character's recipes |
| `/cv debug` | Prints what the batch knows about each craft, for bug reports |

Each option's command in the table above switches it on or off. `/craftyvendor` works too.

## Known issues

The causes below come from reading the code. **They haven't been confirmed in game**, so treat them as where to look
first.

### 1. Bag space is still slightly off

**What you see:** now and then a round collects a little too much, and the bags fill up before crafting is done.
**Workaround:** keep a few slots free beyond what it asks for, or sell part-way through. Crafting stops safely when
the bags are full; make room and press **Start crafting** again.

The calculation simulates the batch craft by craft (`Bags.Simulate`) and keeps one slot spare (`Bags.SLACK`). Likely
reasons it still misses:

- **Mail comes in whole attachments.** Several materials can each overshoot, which one spare slot may not cover
  (`Mail.lua`, `FindAttachment`).
- **It assumes stacks are fully merged.** Real bags hold partial stacks of the same item.
- **Recipes sharing a material** in one batch each count the same units in the bags as their own (`RoundInput` and
  `ReservedByOthers` in `Batch.lua`).
- **Unknown stack sizes count as 1** until the game loads the item, so numbers can jump just after login.
- **Start crafting doesn't check bag room.** It makes everything the materials allow.
- **Only bags 0 to 4 count.** Special bags are left out of the free slots, but items inside them are still counted.

### 2. The number of vendor items bought can be wrong

**What you see:** **Buy** sometimes gets too many or too few of a vendor material, or the count beside it doesn't match
what you bought.
**Workaround:** check the count against your bags before pressing **Buy** again, and wait a second between clicks.

Purchases are counted by comparing bags and gold (`Reconcile` in `Batch.lua`). Likely reasons, most suspicious first:

- **Purchases can fall between two checks.** Buying takes a step every 0.3s and the check runs 0.4s after the first
  change it sees. If the items arrive before a check and the gold changes after it (or the reverse), neither side
  matches, and that purchase is never counted. **Buy** then buys it again.
- **The price is fixed when the batch starts.** Units are capped at gold paid divided by that price, so a discount or
  an out-of-date price counts too few (`CreditPurchase`).
- **The button comes back before the count catches up**, so a quick second click can buy twice.
- **Buying and selling in the same moment** partly cancel out, because only the net gold change is seen.
- **Vendor items you already had are ignored** when working out how many to buy.
- **The target moves.** In rounds it depends on the bag calculation above (`VendorTarget`), so issue 1 feeds this one.

**Suggested fix:** work out vendor materials the way mail materials already are (`Batch.MailCount`): save how many were
in the bags when the batch started, then count what's there now plus what crafting used. Use the gold change only for
the money totals, and carry any unmatched change into the next check instead of dropping it.

### 3. Smaller issues and limits

- **Buying back** an item you sold isn't taken off the sales total.
- **Buying again for a recipe already in the batch** adds a second entry for it instead of growing the first.
- **Only the listings loaded by the first search page** are used. "Limited by supply: more listings may exist" means
  there could be more.
- **Two recipes making the same item:** only one of them is considered as an intermediate.
- **Other characters' bags** can't be seen, so their recipes show only the slots needed.
- **Manual material prices** (`priceOverrides`) work, but have no screen for setting them.
- **English only.** Text isn't set up for translation.

## Planned feature: a profit vs. spend slider

**Not built yet.** Crafty Vendor always recommends the peak: the most total profit, however thin the last crafts are.
When material prices swing a lot, most of the profit comes from the cheap listings, and the rest of the spend earns very
little. Sometimes 30% of the materials would get you 90% of the profit. A slider should let the player choose that
trade-off: less gold tied up, less to carry and craft, for slightly less profit.

A mild example, with the vendor paying 250c and 36c of vendor materials per craft:

| Listings bought | Crafts | Auction house spend | Profit |
| --- | --- | --- | --- |
| 24 at 205c | 24 (18%) | 49s 20c (17%) | 216c (52%) |
| + 8 at 211c, 71 at 212c | 103 (75%) | 2g 16s 60c (75%) | 382c (92%) |
| + 34 at 213c (the peak) | 137 | 2g 89s 2c | 416c |

The bigger the price swing, the better the trade.

**The maths to work out.** The flyout shows an *average* price per material, and an average hides this: it can't show
which part of the spend earns the profit. The slider has to work from the listings themselves, craft by craft.
`Calc.FindPeak` already prices each craft that way to find where to stop, but it keeps only the final totals. A
starting point:

1. Have `Calc.FindPeak` record the running crafts, spend and profit after each craft. That is the profit curve.
2. Let the slider set a share of the peak profit (100% is today's behaviour), and pick the fewest crafts that reach it.
   A minimum return on the last craft (profit / cost) is another option worth trying.
3. Run `FindPeak` again with that count as `maxCrafts`, so the shopping list, bag space and batch all follow.
4. Show the trade plainly, for example "92% of the profit for 75% of the spend".

Whole vendor bundles (`FindPeakWholeBundles`) still have to be respected, which may move the count a little.

## For developers

### Where things are

Files load in the order listed in `CraftyVendor.toc`. They share the addon's private table (`ns`).

| File | Job |
| --- | --- |
| `Calc.lua` | The profit maths. Pure Lua with no game calls |
| `Core.lua` | Defaults, saved settings, events (`ns.On`), `/cv`, and shared helpers |
| `Recipes.lua` | Saves recipes from open profession windows, for every character |
| `Prices.lua` | Captures auction listings, and queues searches within the game's limits |
| `Bags.lua` | Free slots, stack sizes and the bag simulation |
| `Merchant.lua` | Vendor prices and bundles; buying and selling an exact count |
| `Mail.lua` | Taking the batch's items from the mailbox |
| `Session.lua`, `Products.lua` | Totals per play session and per product |
| `Batch.lua` | The batch: starting, rounds, step ticking and crediting purchases, crafts and sales |
| `Shopping.lua` | The temporary Auctionator list, and noticing purchases |
| `Flyout.lua`, `Options.lua`, `Workflow.lua`, `Summary.lua` | The windows (`Workflow.lua` is the Batch window) |
| `CraftyVendor.xml` | Templates for the side tab and the table background |

How a recipe flows through it:

```
Recipes.GetKnown ─┐
Prices.snapshot ──┼─> Flyout Evaluate ──> Calc.FindPeak ──> row in the list
Merchant.Known ───┘                                            │ Buy on AH
                                                               v
Summary <── Session / Products <── Batch.Start <── Shopping.Create + first purchase
                                      │
                                      └─> Workflow buttons ──> Mail / Merchant / crafting
```

### Integrating it into another addon

`Calc.lua` is the easiest piece to lift out. Describe a recipe and its listings, and it returns the peak:

```lua
local peak = ns.Calc.FindPeak({
  revenuePerCraft = 250,                                 -- what the vendor pays for one craft, in copper
  recipe = {
    materials  = { { itemID = 1, quantity = 1 } },       -- bought on the auction house, or crafted
    vendorMats = { { itemID = 2, quantity = 1, price = 36 } },
  },
  sources = {
    [1] = { listings = { { price = 205, quantity = 24 }, { price = 211, quantity = 8 } } }, -- cheapest first
  },
}, maxCrafts, budget)                                    -- both optional
-- peak.crafts, peak.profit, peak.spent, peak.ah, peak.vendor, peak.intermediates, peak.limitedBySupply...
```

The comment at the top of `Calc.lua` covers intermediates and every returned field. After that, the natural split is:

- **Finding recipes:** `Calc`, `Recipes`, `Prices` and `Merchant`, plus `Prepare` and `Evaluate` in `Flyout.lua`. Those
  two are local functions, so move them to their own file if you replace the flyout.
- **Doing the work:** `Batch`, `Bags`, `Mail`, `Merchant` and `Shopping`. `Batch.Start(r)` takes the row that `Evaluate`
  returns. `Batch.lua` calls `Workflow.Show` and `Summary.Refresh` directly; other updates go through `OnChanged`
  callbacks, and each holds **one** function, so assigning it replaces ours.

What it touches outside its own table, to check for clashes:

- **Saved variables:** `CraftyVendorDB` (account) and `CraftyVendorCharDB` (character). They're tied to the addon's
  folder name, so moving the code to another addon starts with empty data unless you migrate it.
- **Global frames:** `CraftyVendorFlyout`, `CraftyVendorWorkflow`, `CraftyVendorSummary`, and the scroll frames
  `CraftyVendorScroll`, `CraftyVendorSummaryScroll` and `CraftyVendorOptionsScroll`.
- **XML templates:** `CraftyVendor_Tab` and `CraftyVendor_InsetTemplate`.
- **Popups:** `CRAFTYVENDOR_RESET_SESSION`, `CRAFTYVENDOR_CLEAR_HISTORY` and `CRAFTYVENDOR_DISMISS_BATCH`.
- **Hook:** `C_AuctionHouse.ConfirmCommoditiesPurchase`, to see purchases.
- **Shared frame:** `AuctionHouseFrameTabSideBar`, using AllTheThings' conventions (see [CLAUDE.md](CLAUDE.md)).
- **Auctionator:** its public API with caller ID `CraftyVendor`, plus a few internals its API doesn't cover, guarded
  where they're called. [docs/auctionator-integration.md](docs/auctionator-integration.md) has the details.
- **The addon's name** is also written out in `Merchant.lua` (`ADDON_ACTION_BLOCKED`).

### Things worth knowing

- Forever (interface 16001) uses the **modern** auction house API with commodities: you can buy part of a listing, and
  prices are exact to the copper. Classic Era code and documentation will mislead you.
- The game can hide event values in combat. Check event arguments with `ns.AnySecret(...)` before comparing them.
- Auctionator stores only each item's lowest price, not the listings, so it can't give a peak. That is why Crafty Vendor
  reads live search results.
- Don't replace the bag simulation with a formula. Formulas were tried and broke on recipes that use the same material
  directly and through an intermediate, such as Rough Dynamite.
- A new setting needs a default in `ns.DEFAULTS` and an entry in `Flyout.OPTIONS`. The options page and `/cv` command
  follow from that.

### Tests

The profit maths has tests that run under plain Lua 5.1 or later, from the repo's root:

```powershell
lua tests/test_calc.lua
```

Everything else needs the game. There are no automated tests for `Batch.lua` or `Bags.lua`, which is where both main
known issues are. `Bags.Simulate` only needs stack sizes and one setting, so it would be the best place to add some.

### More documents

- [docs/spec.md](docs/spec.md): the original design. The addon has grown past it, so where they differ, trust the code.
- [docs/auctionator-integration.md](docs/auctionator-integration.md): what Auctionator offers other addons.
- [CLAUDE.md](CLAUDE.md): working notes, written for AI coding assistants but useful to anyone.

## License

Public domain, under [the Unlicense](LICENSE). Use it, change it, rename it, build it into your own addon or sell it. You
don't need to ask or give credit.
