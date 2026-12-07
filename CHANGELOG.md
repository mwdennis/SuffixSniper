# Changelog

## v0.1.17

- Sniper tab restyled like Auctionator: raised tab-style column headers with a sort arrow on the sorted column (down = highest first), divider lines between columns, and each setting at the top in its own matching box (hover one for the command that changes it)

## v0.1.16

- Deals for item + suffixes **you've sold before** (from your sale mails) are highlighted in gold, noted "sold 2x", and listed first; the row tooltip says when you last sold one and for how much
- The deal list is sorted by **Under %**, highest first, by default (previously-sold suffixes still on top; clicking a column sorts by it within each group)

## v0.1.15

- The Sniper tab's header also shows Max buy (between Min profit and Min under) and the Selling tab Markup (after Min under)

## v0.1.14

- Auctionator's Selling tab: when nobody is listed at or below the value (or nobody at all), the price is the suffix's recent asking price (Auctionator's history), up to 25% above the value and still 1s under the cheapest other listing. `/ssn markup <%>` sets the cap (0 = always the value). The chat line says which rule set the price. The tooltip's "list at" is unchanged (the plain value, or 1s under a cheaper listing)

## v0.1.13

- **Auctionator's Selling tab uses the "list at" price** for suffixed greens: after Auctionator searches the item's current listings, Suffix Sniper sets the price to the item's value, capped just under the cheapest *other* listing of the same suffix (yours don't count), and says so in chat. Items without a value keep Auctionator's price. `/ssn autoprice` turns it off

## v0.1.12

More robust values, so one seller's high asking prices can't make a bad buy look like a deal (e.g. Master's Leggings of the Prophet valued at 97g from ~6 days of a single 125-150g listing, while "of the Prophet" typically fetches ~1.3x):
- Auctionator history uses each day's **lowest** listing price instead of the day's highest cheapest price
- An item's own suffix premium is **combined with the typical premium across all items**, weighted by how many days of data the item has (`premiumPriorDays`, default 7). Thin data stays near the typical premium; plenty of data keeps the item's own
- **Guard**: history more than 2.5x the TSM model is distrusted and the model is used instead, shown as "uncertain" (`/ssn guard <ratio>`, 0 = off). Your own sales are never overridden

## v0.1.11

- Summary scans now check (nearly) everything: right after Auctionator's scan most items' details haven't loaded, and those results were skipped (e.g. 25,190 of 25,315). They're now retried every second for up to 20 seconds before the scan is analysed
- Deal tooltips for summary-scan deals show the suffix's actual stats (a link built from the suffix's bonus ID) instead of Blizzard's generic "items in this group may vary"; after Find they show the exact auction

## v0.1.10

- Relisting costs use WoW Forever's faction auction house deposits: 5% (2h), 20% (8h) or 60% (24h) of the vendor price, at least 1 copper. `/ssn duration` (2, 8 or 24) sets your usual listing duration (default 8h) and replaces `/ssn deposit`
- Analyze no longer shows listings you've bought, or that Find found gone: they're taken out of the saved scan. For summary scans, the next-cheapest listing Find saw takes the bought one's place, so Analyze judges what's actually left

## v0.1.9

- **Competing listings count.** A deal's resale price is now the lower of its value and just under the cheapest other listing of the same item + suffix (`/ssn undercut`, default 1s), and profit is worked out from that. Replicate scans see every listing; for summary scans, **Find** loads them and rechecks the deal, warning before you buy if the others make it unprofitable
- The deal list's Value column is now **Resell at**; the Note column shows how many others are listed and from what price. Note stretches to the panel's edge with shorter wording ("base", "2 from 14g"), and the row tooltip has the full notes
- **Always blend** (new default): whenever per-suffix history (Auctionator's or your scans) and the TSM model both exist, the value is their average, since history is asking prices and the model is based on actual sales. Your own sales of a suffix still stand alone. `/ssn blenddays 7` restores "history alone after 7 days"
- **TSM model uses the item's own suffix premium** when Auctionator has prices for 3+ of its suffixes (e.g. High Councillor's Gloves of Shadow Wrath: 8.4x, not the ~39x that a few 100-200g level-60 Shadow Wrath listings gave across all items); the cross-item premium is only a fallback
- **Price advice on item tooltips** for suffixed greens anywhere (bags, links, the AH): suggested listing price, value and its source, the lowest listed price and how many (from the last scan or Find), and what you paid if you bought it with Suffix Sniper, with the profit at that price (`/ssn tooltip` turns it off). It also shows the value's breakdown (your sales, scans, Auctionator history, TSM model with its premium) and, when others are listed well under value, "Worth, if you can wait"

## v0.1.8

- **Suffix premiums learned across all items**: from Auctionator's per-suffix history, how much each suffix sells for compared with the item's typical suffix, by item-level band (`/ssn premiums` lists them)
- **TSM model value**: TSM's region sale average for the plain item (TSM doesn't track suffixes) x the suffix's premium
- New default price mode **blend**: per-suffix evidence (your sales, then own scans, then Auctionator's history) once it covers 7 days; with less, averaged with the TSM model; with none, the model. Other modes: history, model, conservative
- **Sell-through filter** from TSM's region data: skips items whose listings sell less than 20% of the time or fewer than 0.5 per day, and subtracts the deposits of listings expected to expire from each deal's profit (`/ssn salerate`, `/ssn minsold`, `/ssn deposit`)
- **Your sales are recorded** from "Auction successful" mails, per item + suffix; 3+ sales of a suffix set its value (`/ssn sales`, `/ssn stats` with flip profit)
- Find no longer gets stuck on "Looking up...": it waits for the auction house's request throttle, retries a lookup that gets no answer, then tries the plain item, and finally says the auction house didn't answer instead of hanging. `/ssn debug` shows the lookup's requests and replies
- Buy only reports a purchase once your gold actually drops by the price; otherwise it says no gold was taken, or repeats the game's error, instead of "Purchase sent". `/ssn debug` lists the auction house events and messages seen while buying
- Fixed Buy being blocked by the game ("blocked Auctionator"): the Buy click no longer reads any value created from Auctionator's data before placing the purchase
- The deal tooltip shows every price source, the premium, the model, sale rate and relisting cost

## v0.1.7

- Uses Auctionator's scans directly, in either of its modes: when an Auctionator full scan finishes, Suffix Sniper is handed the results. Replicate mode gives every auction; summary mode gives the cheapest auction of each item + suffix (the one worth sniping)
- New price source: Auctionator's per-suffix price history (the median daily price over recent days, not counting today), so deals can be found from the first scan instead of after 3 days of our own history. Default order: own history, then Auctionator's history, then TSM
- When there's no own history, "other suffixes" price comes from Auctionator's plain item history
- The Full Scan button starts Auctionator's scan in whichever mode Auctionator is set to; in summary mode there is no 15-minute limit, so no countdown
- The status shows Auctionator's scan starting, its progress, and the result; Analyze re-checks the last scan with the current settings
- Find works for summary-mode results, using the exact item + suffix key from the scan
- A scan is only analysed once (the game's repeated "data loading" events no longer restart it)
- `/ssn debug` shows the scan source and whether Suffix Sniper is listening to Auctionator

## v0.1.6

- Full Scan shows what's happening: a waiting timer after you click, a progress percentage while analysing, and a chat message and sound when it's done
- If no scan data comes back within 90 seconds, the status explains why (usually the server's 15-minute limit) instead of waiting forever
- The Full Scan button shows a countdown until the next scan is allowed, counting scans started by Auctionator too
- `/ssn debug` shows when scan data last arrived, the cooldown, and how many auctions the game currently holds

## v0.1.5

- Rebuilt the tab row layout. The row's order is recorded once, as the other addons set it up, and each layout re-chains every tab to the one before it (Sniper just before TSM). Tabs only ever anchor leftwards, so the layout can't loop however other addons anchor theirs (fixes Sniper landing on top of Buy and tabs disappearing)
- The tab order is saved between reloads (by tab name or label), so even the first open after a `/reload` is laid out as soon as the other addons' tabs exist (checked every couple of frames for the first few seconds); `/ssn resettabs` makes it re-learn the order
- The recorded layout is reapplied the instant the auction house opens, so the TSM tab no longer briefly hangs outside the window; the row is re-laid out whenever it's found disturbed

## v0.1.4

- Fixed the tab row breaking after opening TSM's auction UI: tabs are only laid out while Blizzard's auction house window is on screen, and again whenever you switch back to it
- Fixed the Sniper tab stretching across the screen after opening the auction house with TSM's UI first: our tab is no longer in Blizzard's tab list (which other code re-lays out), and it snaps back if anything else moves or stretches it
- Tab fitting refuses to touch a row that doesn't start with Blizzard's Buy tab, or that would produce oversized tabs

## v0.1.3

- Finds other addons' tabs (Auctionator, Waylaid, TSM) by their position in the tab row, since they aren't attached to the auction house window; `/ssn debug` lists them
- Skips protected frames while looking for tabs (fixes the "secret boolean value" error)
- Tab label shortened to "Sniper" (full name on hover); when the tab row is wider than the auction house window, every tab is narrowed to its label plus even padding so the row fits
- Only buttons with a text label and tab height count as tabs (Bagnon bag slots were being pulled into the row)
- Sniper tab highlights like the other tabs when selected, and no longer starts out half-highlighted; clicking any other tab (including Waylaid and TSM) closes the panel
- Window title reads "Suffix Sniper" on our tab; panel header moved clear of the portrait

## v0.1.2

- The Suffix Sniper tab now sits just left of the TSM tab (TSM's tab moves right to make room); without TSM it goes after the last tab

## v0.1.1

- Tab no longer hidden under Auctionator's tabs
- `/ssn debug` shows where the tab is and any setup error

## v0.1.0 (unreleased)

- Suffix Sniper tab in the auction house window
- Reads Auctionator (or its own) full scans and keeps per-suffix price history
- Prices from own history, TradeSkillMaster and Auctionator, with three trust modes
- Premium suffix list plus automatic detection of high-value suffixes
- Find-then-Buy purchasing with a max buyout cap and a purchase log
