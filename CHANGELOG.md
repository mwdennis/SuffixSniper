# Changelog

## v0.1.5

- When the auction house opens, the last good tab layout is reapplied instantly, so the TSM tab no longer briefly hangs outside the window when reopening; the full layout from live positions runs once the window has settled
- Moving a tab can no longer make tabs disappear: if the game refuses a new position, the tab's previous position is restored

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
