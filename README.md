# Suffix Sniper

A World of Warcraft: Forever addon that finds green items with premium suffixes
(*of the Monkey*, *of the Tiger*, *of the Eagle*, ...) listed at plain-suffix prices, so you can
buy them and relist them for what they're worth.

It adds a **Suffix Sniper** tab to the bottom of the auction house window and builds on two addons
you already use:

- **Auctionator**: its *Full Scan* pulls every auction on the house in one go. When a full scan
  finishes (Auctionator's or the one on our tab), Suffix Sniper reads the same results.
  No second scan needed.
- **TradeSkillMaster**: market values per item variant (`DBMarket` by default, any TSM price
  string works).

Both are optional; with neither installed it still works off its own scan history.

## How it decides what to buy

1. **Scan.** Auctionator's full scan (either mode) hands its results to Suffix Sniper: every auction (replicate mode) or the cheapest auction of each item + suffix (summary mode).
2. **Value each item + suffix** from:
   - **your own sales** of that exact suffix (read from "Auction successful" mails),
   - **per-suffix price history**: Suffix Sniper's own scans and Auctionator's history,
   - **the TSM model**: TSM's region sale average for the plain item × the suffix's **premium**. TSM's Forever data has no suffixes, so the premium is learned across all items from Auctionator's history ("of the Monkey sells for ~3× the item's typical suffix at this item level").

   Auctionator history uses each day's lowest listing price, and an item's own suffix premium is combined with the typical premium across all items (more weight to the item the more days of data it has). If history is more than 2.5x the TSM model, it's treated as unreliable and the model is used ("uncertain"; `/ssn guard`).

   In the default **blend** mode, per-suffix evidence is used on its own once it covers 7 days; with less, it's averaged with the TSM model; with none, the model is used.
3. **Skip slow sellers.** TSM's region sale rate and sold-per-day filter out items that mostly expire unsold, and the deposits of the listings expected to expire are subtracted from the profit.
4. **Flag** a listing when, after the AH cut and those deposits, it makes at least the minimum profit (5g) and is at least 30% under value. Listings priced like the item's ordinary suffixes get a **base price** note.

## Buying

Select a row, click **Find** (re-checks the auction is still there at that price or lower), then
click **Buy**. Double-clicking a row runs Find. Every purchase takes your own click; the game requires
that, and it keeps you from buying something that changed.

Hover a row to see every price source, what the item's other suffixes sell for, and the seller.

## Commands

| Command | What it does |
|---|---|
| `/ssn` | Open the tab (at the auction house) |
| `/ssn minprofit 10g` | Minimum profit per auction |
| `/ssn discount 40` | Minimum % under value |
| `/ssn maxbuy 200g` | Never flag auctions above this (0 = no cap) |
| `/ssn ahcut 15` | Use 15 for the neutral Blackwater auction house |
| `/ssn mode blend` (or `history`, `model`, `conservative`) | Which price to trust |
| `/ssn source DBRegionMarketAvg` | TSM price for the plain item (default `DBRegionSaleAvg`) |
| `/ssn salerate 20` / `/ssn minsold 0.5` | Skip items that sell less often than this (0 = off) |
| `/ssn duration 2` | Hours you usually list for (2, 8 or 24); sets the deposit used for relisting costs |
| `/ssn premiums [suffix]` | Learned suffix premiums |
| `/ssn sales` | Recent sales from your mail |
| `/ssn autoprice` | Let Auctionator's Selling tab use the "list at" price (on by default) |
| `/ssn markup 25` | Selling tab: when nobody's listed cheaper, go up to this % above value towards the recent asking price |
| `/ssn days 5` | Days of own history needed before it's trusted |
| `/ssn premium add of the Skyborne` | Add a suffix to the premium list |
| `/ssn all` | Also show non-premium suffixes |
| `/ssn blues` | Include blue items |
| `/ssn analyze` | Re-check the last full scan |
| `/ssn stats` | Purchases, sales and flip profit |

## Install

Download the latest zip from **Releases** and extract it to
`World of Warcraft\_forever_\Interface\AddOns\` so you end up with `AddOns\SuffixSniper\SuffixSniper.toc`.

If the game lists the addon as out of date, run `/dump select(4, GetBuildInfo())` and put that
number on the `## Interface:` line of `SuffixSniper.toc`.

## Development

- `main` is always installable. Work on a branch and open a pull request.
- CI (GitHub Actions) runs `luacheck` and the `busted` unit tests in `spec/` on every push and PR.
  `Logic.lua` holds everything that doesn't touch the game API, so most fixes can be tested there.
- To release: update `CHANGELOG.md`, then `git tag v0.2.0 && git push --tags`. The release workflow
  builds the zip with the BigWigs packager and attaches it to a GitHub release.

Local testing: symlink the repo into your AddOns folder and `/reload` after changes.

## Known unknowns (check in game)

These parts use the modern auction house API that Forever shares with retail, and haven't been run
on a live Forever client yet:

- How Forever encodes suffixes in item links. Grouping uses the item name, which works either way;
  the buy lookup tries the exact item + suffix first and falls back to the plain item.
- Whether TSM's Forever price data tells suffixes apart. If it doesn't, `history` mode (the default)
  is the one to use.
- The tab's look: it uses the auction house's own tab template when available.
