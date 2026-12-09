-- Run with: busted (from the repo root)
local ns = assert(loadfile("Logic.lua"))("SuffixSniper", {})
local Logic = ns.Logic

local LINK = "|cff1eff00|Hitem:9790:0:0:0:0:0:-17:0:60:0:0:0:0|h[Bandit's Cloak of the Monkey]|h|r"

local SETTINGS = { ahCut = 0.05, minProfit = 50000, minDiscount = 0.30, maxBuyout = 5000000, baseTolerance = 1.25 }

describe("links", function()
  it("reads name, item id and suffix id", function()
    assert.are.equal("Bandit's Cloak of the Monkey", Logic.NameFromLink(LINK))
    assert.are.equal(9790, Logic.ItemIDFromLink(LINK))
    assert.are.equal(-17, Logic.SuffixIDFromLink(LINK))
  end)
  it("returns 0 suffix id when missing", function()
    assert.are.equal(0, Logic.SuffixIDFromLink("|Hitem:2589|h[Linen Cloth]|h"))
  end)
end)

describe("ParseSuffix", function()
  it("splits the suffix off the base name", function()
    assert.are.equal("of the Monkey", Logic.ParseSuffix("Bandit's Cloak of the Monkey", "Bandit's Cloak"))
  end)
  it("ignores fixed names containing 'of'", function()
    assert.is_nil(Logic.ParseSuffix("Blade of Cunning", "Blade of Cunning"))
  end)
  it("ignores unrelated names", function()
    assert.is_nil(Logic.ParseSuffix("Bandit's Cloakwrap", "Bandit's Cloak"))
    assert.is_nil(Logic.ParseSuffix(nil, "x"))
  end)
end)

describe("Median", function()
  it("can keep fractions for ratios", function()
    assert.are.equal(2.5, Logic.Median({ 2, 3 }, true))
  end)
  it("handles odd, even and empty lists", function()
    assert.are.equal(3, Logic.Median({ 5, 1, 3 }))
    assert.are.equal(2, Logic.Median({ 1, 3 }))
    assert.is_nil(Logic.Median({}))
  end)
  it("does not modify the input", function()
    local t = { 3, 1, 2 }
    Logic.Median(t)
    assert.are.same({ 3, 1, 2 }, t)
  end)
end)

describe("IsPremium", function()
  it("matches the list case-insensitively", function()
    assert.is_true((Logic.IsPremium("of the monkey", { "of the Monkey" })))
  end)
  it("flags suffixes that sell well above the item's base", function()
    local yes, why = Logic.IsPremium("of the Skyborne", {}, 300, 100, 1.5)
    assert.is_true(yes)
    assert.are.equal("auto", why)
    assert.is_false((Logic.IsPremium("of the Boar", {}, 120, 100, 1.5)))
  end)
end)

describe("history", function()
  it("needs enough days before giving a value", function()
    local h = {}
    Logic.RecordDay(h, 100, 1000)
    Logic.RecordDay(h, 100, 3000) -- same day averages to 2000
    Logic.RecordDay(h, 101, 4000)
    assert.is_nil((Logic.MarketValue(h, 3)))
    Logic.RecordDay(h, 102, 5000)
    local v, days = Logic.MarketValue(h, 3)
    assert.are.equal(4000, v)
    assert.are.equal(3, days)
  end)
  it("prunes old days", function()
    local h = { [1] = { 1, 1 }, [10] = { 1, 1 } }
    Logic.Prune(h, 5)
    assert.is_nil(h[1])
    assert.is_not_nil(h[10])
  end)
end)

describe("EvaluateListing", function()
  it("accepts a premium item priced like a plain one", function()
    -- worth 50g, listed at 8g, other suffixes sell for 7g
    local r = Logic.EvaluateListing(80000, 1, 500000, 70000, SETTINGS)
    assert.is_not_nil(r)
    assert.are.equal(395000, r.profit) -- 50g * 0.95 - 8g
    assert.is_true(r.pricedAsBase)
  end)
  it("rejects thin margins", function()
    assert.is_nil(Logic.EvaluateListing(450000, 1, 500000, nil, SETTINGS))
  end)
  it("rejects anything above the max buyout", function()
    local s = { ahCut = 0.05, minProfit = 0, minDiscount = 0, maxBuyout = 100000 }
    assert.is_nil(Logic.EvaluateListing(200000, 1, 10000000, nil, s))
  end)
  it("subtracts expected relisting costs", function()
    local r = Logic.EvaluateListing(80000, 1, 500000, nil, SETTINGS, 100000)
    assert.are.equal(295000, r.profit)
    assert.is_nil(Logic.EvaluateListing(80000, 1, 500000, nil, SETTINGS, 380000)) -- under 5g left
  end)
  it("uses unit prices for stacks", function()
    local r = Logic.EvaluateListing(100000, 2, 200000, nil, SETTINGS)
    assert.are.equal(280000, r.profit) -- (20g*0.95 - 5g) * 2
  end)
end)

describe("ChooseValue", function()
  it("blend: always averages history with the model by default", function()
    local v, src = Logic.ChooseValue({ auctionator = 300, auctionatorDays = 30, model = 500 }, "blend", 0)
    assert.are.equal(400, v)
    assert.are.equal("blend", src)
  end)
  it("blend: own sales still stand alone", function()
    assert.are.equal(250, (Logic.ChooseValue({ sales = 250, auctionator = 300, model = 500 }, "blend", 0)))
  end)
  it("blend with blendDays set: uses direct history once it covers enough days", function()
    local v, src = Logic.ChooseValue({ history = 300, historyDays = 10, model = 500 }, "blend", 7)
    assert.are.equal(300, v)
    assert.are.equal("history", src)
  end)
  it("blend: averages thin direct history with the model", function()
    local v, src = Logic.ChooseValue({ auctionator = 300, auctionatorDays = 3, model = 500 }, "blend", 7)
    assert.are.equal(400, v)
    assert.are.equal("blend", src)
  end)
  it("blend: falls back to the model, or to direct alone", function()
    assert.are.equal(500, (Logic.ChooseValue({ model = 500 }, "blend", 7)))
    assert.are.equal(300, (Logic.ChooseValue({ history = 300, historyDays = 3 }, "blend", 7)))
    assert.is_nil(Logic.ChooseValue({}, "blend", 7))
  end)
  it("prefers own sales over everything as direct evidence", function()
    local v, src = Logic.ChooseValue({ sales = 250, history = 300, historyDays = 20, model = 500 }, "blend", 7)
    assert.are.equal(250, v)
    assert.are.equal("sales", src)
  end)
  it("history mode prefers own scans, then Auctionator, then the model", function()
    assert.are.equal(300, (Logic.ChooseValue({ history = 300, auctionator = 100, model = 500 }, "history")))
    assert.are.equal(100, (Logic.ChooseValue({ auctionator = 100, model = 500 }, "history")))
    assert.are.equal(500, (Logic.ChooseValue({ model = 500 }, "history")))
  end)
  it("model mode prefers the model", function()
    assert.are.equal(500, (Logic.ChooseValue({ history = 300, model = 500 }, "model")))
    assert.are.equal(300, (Logic.ChooseValue({ history = 300 }, "model")))
  end)
  it("conservative mode takes the lowest", function()
    local v, src = Logic.ChooseValue({ history = 300, auctionator = 100, model = 500 }, "conservative")
    assert.are.equal(100, v)
    assert.are.equal("auctionator", src)
  end)
end)

describe("ChooseValue guard", function()
  it("distrusts history far above the model (Master's Leggings of the Prophet)", function()
    local v, src = Logic.ChooseValue({ auctionator = 1102000, auctionatorDays = 6, model = 188000 }, "blend", 0, 2.5)
    assert.are.equal(188000, v)
    assert.are.equal("uncertain", src)
  end)
  it("blends as usual when they roughly agree (High Councillor's Gloves of Shadow Wrath)", function()
    local v, src = Logic.ChooseValue({ auctionator = 251400, auctionatorDays = 9, model = 220000 }, "blend", 0, 2.5)
    assert.are.equal(235700, v)
    assert.are.equal("blend", src)
  end)
  it("never overrides your own sales, and can be turned off", function()
    assert.are.equal(900000, (Logic.ChooseValue({ sales = 900000, model = 100000 }, "blend", 0, 2.5)))
    assert.are.equal(500000, (Logic.ChooseValue({ history = 900000, historyDays = 5, model = 100000 }, "blend", 0, 0)))
  end)
end)

describe("ShrinkPremium", function()
  it("pulls a thinly-backed premium towards the typical one", function()
    local p = Logic.ShrinkPremium(20.9, 6, 1.44, 7) -- leggings: 6 days, one seller's high asks
    assert.is_true(p > 4.5 and p < 5.5)
  end)
  it("keeps a well-backed premium close to its own value", function()
    local p = Logic.ShrinkPremium(8.4, 9, 7.3, 7) -- gloves
    assert.is_true(p > 7.5 and p < 8.4)
  end)
  it("uses whichever premium exists", function()
    assert.are.equal(3, Logic.ShrinkPremium(nil, 0, 3, 7))
    assert.are.equal(4, Logic.ShrinkPremium(4, 5, nil, 7))
  end)
end)

describe("SuffixPremiums", function()
  local function Item(band, prices) return { band = band, suffixes = prices } end
  it("learns each suffix's ratio to the item's median suffix price", function()
    local items = {}
    for i = 1, 5 do
      items[i] = Item(30, { ["of the Monkey"] = 300 * i, ["of the Bear"] = 100 * i, ["of the Boar"] = 100 * i })
    end
    local p = Logic.SuffixPremiums(items, 3, 5)
    assert.are.equal(3, p["of the Monkey"].all)
    assert.are.equal(1, p["of the Bear"].all)
    assert.are.equal(5, p["of the Monkey"].n)
    assert.are.equal(3, Logic.Premium(p, "of the Monkey", 30))
  end)
  it("needs enough suffixes per item and enough items per suffix", function()
    local items = { Item(30, { a = 100, b = 300 }) } -- only 2 suffixes
    assert.are.same({}, Logic.SuffixPremiums(items, 3, 1))
    local few = { Item(30, { a = 100, b = 100, c = 300 }) } -- 1 sample each
    assert.are.same({}, Logic.SuffixPremiums(few, 3, 5))
  end)
  it("falls back to all item levels when a band has too few samples", function()
    local items = {}
    for i = 1, 5 do items[i] = Item(i == 1 and 50 or 30, { a = 100, b = 100, c = 200 }) end
    local p = Logic.SuffixPremiums(items, 3, 4)
    assert.are.equal(2, Logic.Premium(p, "c", 50)) -- band 50 has 1 sample: uses all
    assert.is_nil(Logic.Premium(p, "unknown", 30))
  end)
end)

describe("ItemPremium", function()
  it("uses this item's own suffix prices", function()
    -- High Councillor's Gloves: Shadow Wrath ~25g14s, ordinary suffixes ~2g95s
    local prices = { ["of Shadow Wrath"] = 251400, ["of Intellect"] = 29500, ["of Spirit"] = 29500,
      ["of the Owl"] = 29500, ["of Stamina"] = 29200 }
    local p = Logic.ItemPremium(prices, "of Shadow Wrath", 3)
    assert.is_true(p > 8.4 and p < 8.6)
  end)
  it("needs the suffix and enough priced suffixes", function()
    assert.is_nil(Logic.ItemPremium({ a = 1, b = 2, c = 3 }, "d", 3))
    assert.is_nil(Logic.ItemPremium({ a = 1, b = 2 }, "a", 3))
  end)
end)

describe("LevelBand", function()
  it("groups item levels in tens", function()
    assert.are.equal(30, Logic.LevelBand(37))
    assert.is_nil(Logic.LevelBand(nil))
  end)
end)

describe("Deposit", function()
  it("uses Forever's rates by duration, at least 1 copper", function()
    assert.are.equal(454, Logic.Deposit(9085, 2)) -- 90s85c vendor price, 2h: 4s54c (seen in game)
    assert.are.equal(1817, Logic.Deposit(9085, 8))
    assert.are.equal(5451, Logic.Deposit(9085, 24))
    assert.are.equal(1, Logic.Deposit(5, 2))
    assert.are.equal(0, Logic.Deposit(nil, 2))
    assert.are.equal(0, Logic.Deposit(9085, 12))
  end)
end)

describe("RelistCost", function()
  it("charges the expected expired listings' deposits", function()
    assert.are.equal(300, Logic.RelistCost(100, 0.25)) -- 4 listings, 3 expire
    assert.are.equal(0, Logic.RelistCost(100, 1))
    assert.are.equal(1900, Logic.RelistCost(100, 0.01)) -- treated as 5%
    assert.are.equal(0, Logic.RelistCost(100, nil))
  end)
end)

describe("PassesSellThrough", function()
  local s = { minSaleRate = 0.2, minSoldPerDay = 0.5 }
  it("rejects slow sellers", function()
    assert.is_false((Logic.PassesSellThrough(0.1, 5, s)))
    assert.is_false((Logic.PassesSellThrough(0.5, 0.1, s)))
    assert.is_true((Logic.PassesSellThrough(0.5, 5, s)))
  end)
  it("lets unknown figures and disabled thresholds through", function()
    assert.is_true((Logic.PassesSellThrough(nil, nil, s)))
    assert.is_true((Logic.PassesSellThrough(0.01, 0.01, { minSaleRate = 0, minSoldPerDay = 0 })))
  end)
end)

describe("ResalePrice", function()
  it("caps the value just under the cheapest competitor", function()
    assert.are.equal(139900, Logic.ResalePrice(159800, 140000, 100))
    assert.are.equal(100000, Logic.ResalePrice(100000, 140000, 100))
    assert.are.equal(100000, Logic.ResalePrice(100000, nil, 100))
    assert.is_nil(Logic.ResalePrice(nil, 140000, 100))
  end)
end)

describe("ListingPrice", function()
  local V = 74810 -- 7g 48s 10c
  it("undercuts a listing at or below the value", function()
    assert.are.same({ 139900, "undercut" }, { Logic.ListingPrice(159800, 140000, 100, 200000, 0.25) })
  end)
  it("uses the recent asking price when it's the highest ask", function()
    assert.are.same({ 85000, "recent" }, { Logic.ListingPrice(V, nil, 100, 85000, 0.25) })
  end)
  it("marks up against a higher live listing when there's no history", function()
    -- High Councillor's Mantle of Frozen Wrath: value 9g 74s 2c, cheapest other 17g 31s.
    assert.are.same({ 121752, "markup cap" }, { Logic.ListingPrice(97402, 173100, 100, nil, 0.25) })
  end)
  it("marks up against a higher live listing when history is lower", function()
    assert.are.same({ 93512, "markup cap" }, { Logic.ListingPrice(V, 570300, 100, 60000, 0.25) })
  end)
  it("caps the recent asking price at the markup", function()
    assert.are.same({ 93512, "markup cap" }, { Logic.ListingPrice(V, 570300, 100, 120000, 0.25) })
  end)
  it("treats no other listings like higher ones", function()
    assert.are.same({ 93512, "markup cap" }, { Logic.ListingPrice(V, nil, 100, 120000, 0.25) })
  end)
  it("stays under a higher listing that's within the markup", function()
    assert.are.same({ 89900, "undercut" }, { Logic.ListingPrice(V, 90000, 100, 120000, 0.25) })
  end)
  it("uses the value when nothing asks for more", function()
    assert.are.same({ V, "value" }, { Logic.ListingPrice(V, nil, 100, 60000, 0.25) })
    assert.are.same({ V, "value" }, { Logic.ListingPrice(V, nil, 100, nil, 0.25) })
  end)
end)

describe("BuyPlan", function()
  -- Mystical Orb of Fiery Wrath: value 7g 56s 76c, listed at 2g 46s 12c, 2g 62s 59c and
  -- (say) 2g 70s; relisting deposits 46s 76c.
  local s = { ahCut = 0.05, minProfit = 30000, minDiscount = 0.5, maxBuyout = 200000, undercut = 100 }
  local orbs = { 24612, 26259, 27000 }
  it("buys all three when buying one would only undercut the next", function()
    local p = Logic.BuyPlan(orbs, 75676, nil, s, 4676, 3)
    assert.are.equal(3, p.count)
    assert.are.equal(75676, p.resale)
    assert.are.equal(42604 + 40957 + 40216, p.total)
    assert.are.equal(24612 + 26259 + 27000, p.cost)
  end)
  it("doesn't buy when the cap stops it short of the gap", function()
    assert.is_nil(Logic.BuyPlan(orbs, 75676, nil, s, 4676, 2))
  end)
  it("buys just one when a cheap listing sits alone under the others", function()
    local p = Logic.BuyPlan({ 20000, 70000, 72000 }, 75676, nil, s, 4676, 3)
    assert.are.equal(1, p.count)
    assert.are.equal(69900, p.resale)
  end)
  it("finishes a set it started", function()
    local p = Logic.BuyPlan({ 26259, 27000 }, 75676, nil, s, 4676, 3, 1)
    assert.are.equal(2, p.count)
    assert.are.equal(75676, p.resale)
  end)
  it("stops when the rest no longer pays", function()
    -- One bought; a new listing at 2g 50s appeared and the max buy is now 2g 60s.
    local capped = { ahCut = 0.05, minProfit = 30000, minDiscount = 0.5, maxBuyout = 26000, undercut = 100 }
    assert.is_nil(Logic.BuyPlan({ 25000, 26259, 27000 }, 75676, nil, capped, 4676, 3, 1))
  end)
end)

describe("LedgerStats", function()
  local DAY = 86400
  local purchases = {
    { name = "Orb of Fiery Wrath", price = 24612, time = 100 },
    { name = "Orb of Fiery Wrath", price = 26259, time = 110 },
    { name = "Cloak of the Monkey", price = 10000, time = 120 },
  }
  local sales = {
    { name = "Orb of Fiery Wrath", price = 75676, cut = 3784, time = 5 * DAY },
    { name = "Gloves of the Bear", price = 50000, cut = 2500, time = 6 * DAY }, -- not a Sniper buy
    { name = "Cloak of the Monkey", price = 30000, cut = 1500, time = 50 }, -- sold before it was bought
  }
  local lost = { { deposit = 1910, time = 6 * DAY } }
  it("matches sales to earlier purchases and subtracts cut, cost and lost deposits", function()
    local totals, held, heldCost, byName = Logic.LedgerStats(purchases, sales, lost, { 0 })
    assert.are.same({ ["Orb of Fiery Wrath"] = 1, ["Cloak of the Monkey"] = 1 }, byName)
    local t = totals[1]
    assert.are.equal(1, t.sold)
    assert.are.equal(75676, t.gross)
    assert.are.equal(3784, t.cut)
    assert.are.equal(24612, t.cost)
    assert.are.equal(1910, t.lost)
    assert.are.equal(75676 - 3784 - 24612 - 1910, t.profit)
    assert.are.equal(2, held)
    assert.are.equal(26259 + 10000, heldCost)
  end)
  it("leaves pending sales out of profit but not in holding", function()
    local pend = { { name = "Orb of Fiery Wrath", price = 75676, cut = 3784, time = 5 * 86400, pending = true } }
    local totals, held = Logic.LedgerStats(purchases, pend, {}, { 0 })
    assert.are.equal(0, totals[1].sold)
    assert.are.equal(0, totals[1].profit)
    assert.are.equal(2, held)
  end)
  it("keeps vendored and disenchanted items apart in the totals", function()
    local buys = { { name = "Ring", price = 27500, time = 1 }, { name = "Ring", price = 10000, time = 2 } }
    local sold = {
      { name = "Ring", price = 25932, cut = 0, time = 10, via = "vendor" },
      { name = "Ring", price = 30000, cut = 1500, time = 11 },
    }
    local t = Logic.LedgerStats(buys, sold, {}, { 0 })[1]
    assert.are.equal(2, t.sold)
    assert.are.same({ count = 1, got = 25932, cost = 27500 }, t.disposed)
  end)
  it("splits profit by the character that sold", function()
    local buys = { { name = "Ring", price = 10000, time = 1 }, { name = "Ring", price = 10000, time = 2 } }
    local sold = {
      { name = "Ring", price = 30000, cut = 1500, time = 10, char = "Peyter-Forever" },
      { name = "Ring", price = 20000, cut = 1000, time = 11, char = "Alt-Forever" },
    }
    local totals = Logic.LedgerStats(buys, sold, { { deposit = 500, time = 12, char = "Alt-Forever" } }, { 0 })
    assert.are.same({ sold = 1, profit = 18500 }, totals[1].byChar["Peyter-Forever"])
    assert.are.same({ sold = 1, profit = 8500 }, totals[1].byChar["Alt-Forever"])
  end)
  it("averages what you paid for the ones held", function()
    -- Swashbuckler's Bracers of Nature's Wrath: 98s 98c and two at 2g 10s 20c.
    local buys = {
      { name = "Bracers", price = 9898, time = 1 },
      { name = "Bracers", price = 21020, time = 2 },
      { name = "Bracers", price = 21020, time = 3 },
    }
    local _, _, _, _, avg = Logic.LedgerStats(buys, {}, {}, { 0 })
    assert.are.equal(17313, avg.Bracers)
    assert.are.equal(18225, Logic.BreakEven(avg.Bracers, 0.05))
  end)
  it("splits by time window", function()
    local totals = Logic.LedgerStats(purchases, sales, lost, { 0, 5.5 * DAY })
    assert.are.equal(1, totals[1].sold)
    assert.are.equal(0, totals[2].sold)
    assert.are.equal(-1910, totals[2].profit)
  end)
end)

describe("break-even floor", function()
  it("is what you paid grossed up for the AH cut", function()
    assert.are.equal(25908, Logic.BreakEven(24612, 0.05)) -- 2g 46s 12c -> 2g 59s 8c
    assert.is_nil(Logic.BreakEven(nil, 0.05))
  end)
  it("skips listings that would mean selling at a loss", function()
    local others = { 21000, 25000, 31000, 40000 }
    assert.are.same({ 31000, 2 }, { Logic.UndercutTarget(others, 100, 25908) })
    assert.are.same({ 21000, 0 }, { Logic.UndercutTarget(others, 100, nil) })
    assert.are.same({ nil, 4 }, { Logic.UndercutTarget(others, 100, 50000) })
  end)
end)

describe("CutLosses", function()
  -- Lists at 1g 82s, 13s deposit, worth 1g to a vendor, sells 29% of the time.
  local base = { price = 18200, cut = 0.05, deposit = 1300, liquidation = 10000, rate = 0.29, trust = 10 }
  local function With(t)
    local o = {}
    for k, v in pairs(base) do o[k] = v end
    for k, v in pairs(t) do o[k] = v end
    return o
  end
  it("keeps listing while it's likely enough to sell", function()
    local r = Logic.CutLosses(With({ expiries = 0, position = 1 }))
    assert.are.equal("keep", r.best)
    assert.are.equal(10, r.more) -- 10 more expiries before vendoring wins
  end)
  it("cuts losses after many expiries", function()
    assert.are.equal("liquidate", Logic.CutLosses(With({ expiries = 10, position = 1 })).best)
  end)
  it("flags extra copies sooner", function()
    assert.are.equal("keep", Logic.CutLosses(With({ expiries = 2, position = 1 })).best)
    assert.are.equal("liquidate", Logic.CutLosses(With({ expiries = 2, position = 3 })).best)
  end)
  it("suggests selling below break-even when that beats holding and vendoring", function()
    -- Break-even holds you at 1g 82s behind a cheap listing (4th in line); 1g 60s is first.
    local r = Logic.CutLosses(With({ expiries = 3, position = 4, market = 16000 }))
    assert.are.equal("below", r.best)
  end)
  it("weighs longer listings: more likely to sell each time, and their expiries say more", function()
    local r8 = Logic.CutLosses(With({ expiries = 0, position = 1 }))
    local r24 = Logic.CutLosses(With({ expiries = 0, position = 1, hours = 24, deposit = 3900 }))
    local r2 = Logic.CutLosses(With({ expiries = 0, position = 1, hours = 2, deposit = 325 }))
    assert.is_true(r24.chance > r8.chance and r8.chance > r2.chance)
    -- Relisting for 24 hours, each further expiry counts as three 8-hour ones, so the
    -- cut-off comes after fewer of them.
    assert.is_true(r24.more < r8.more)
  end)
  it("needs a sale rate", function()
    assert.is_nil(Logic.CutLosses(With({ rate = false })))
  end)
end)

describe("LowestOther", function()
  it("finds the cheapest listing other than this one", function()
    assert.are.equal(140000, Logic.LowestOther({ 120000, 140000, 140000 }, 120000))
    assert.are.equal(120000, Logic.LowestOther({ 120000, 140000 }, 140000))
    assert.are.equal(120000, Logic.LowestOther({ 120000, 120000 }, 120000)) -- a twin at the same price
    assert.is_nil(Logic.LowestOther({ 120000 }, 120000))
  end)
end)

describe("ParseGold", function()
  it("parses plain and g/s/c amounts", function()
    assert.are.equal(125000, Logic.ParseGold("12.5"))
    assert.are.equal(125000, Logic.ParseGold("12g50s"))
    assert.are.equal(5000, Logic.ParseGold("50s"))
    assert.is_nil(Logic.ParseGold("abc"))
  end)
end)
