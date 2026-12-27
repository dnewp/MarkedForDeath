local addonName, ns = ...

--[[
Tests_Wishlist: cases for the ranked wishlists (Wishlist.lua).
]]

local T = ns.Tests
local Wishlist = ns.Wishlist

T.Case("Wishlist: add, move, remove keep one ranked list per character and phase", function()
    local s = {}
    T.True(Wishlist.Add(s, "P-1", 12, 10, 100), "added")
    Wishlist.Add(s, "P-1", 12, 20, 101); Wishlist.Add(s, "P-1", 12, 30, 102)
    local ok, why = Wishlist.Add(s, "P-1", 12, 20, 103)
    T.Eq(why, "already on it", "no duplicates")
    T.True(Wishlist.Move(s, "P-1", 12, 30, -5, 104), "moved past the top clamps")
    T.Eq(table.concat(Wishlist.Get(s, "P-1", 12).items, ","), "30,10,20", "30 is first")
    T.Eq(Wishlist.Rank(Wishlist.Get(s, "P-1", 12), 20), 3, "rank is the position")
    T.True(Wishlist.Remove(s, "P-1", 12, 10, 105), "removed")
    T.Eq(#Wishlist.Get(s, "P-1", 13).items, 0, "another phase is its own list")
    T.Eq(Wishlist.Get(s, "P-1", 12).updatedAt, 105, "updatedAt moves with each change")
end)

T.Case("Wishlist: full at MAX; Adopt takes only a newer list, by rank", function()
    local s = {}
    for i = 1, Wishlist.MAX do Wishlist.Add(s, "P-1", 12, i, 100) end
    local ok, why = Wishlist.Add(s, "P-1", 12, 999, 100)
    T.Eq(why, "full", "capped at 50")
    T.Eq(Wishlist.Adopt(s, "P-1", 12, { updatedAt = 50, items = { { itemId = 7, rank = 1 } } }), false, "older loses")
    T.Eq(Wishlist.Adopt(s, "P-1", 12, { updatedAt = 200, items = {
        { itemId = 8, rank = 2 }, { itemId = "x", rank = 3 }, { itemId = 7, rank = 1 } } }), true, "newer wins")
    T.Eq(table.concat(Wishlist.Get(s, "P-1", 12).items, ","), "7,8", "by rank, junk dropped")
end)

T.Case("Wishlist: Settle moves a phase 0 list; Export leaves phase 0 out", function()
    local s = {}
    Wishlist.Add(s, "P-1", 0, 5, 100)
    T.Eq(#Wishlist.Export(s), 0, "no phase yet: nothing exported")
    Wishlist.Settle(s, "P-1", 12)
    local e = Wishlist.Export(s)
    T.Eq(e[1].phaseId, 12, "moved into the site's phase")
    T.Eq(e[1].items[1].itemId, 5, "item"); T.Eq(e[1].items[1].rank, 1, "rank 1 is most wanted")
end)

T.Case("Wishlist: guards, Remove and Move errors, Settle keeps a filled phase, Export order", function()
    local s = {}
    local ok, why = Wishlist.Add(s, "P-1", 12, "x", 100)
    T.Eq(ok, false, "not an item refused"); T.Eq(why, "not an item", "why")
    local _, why2 = Wishlist.Remove(s, "P-1", 12, 5, 100)
    T.Eq(why2, "not on it", "remove of a stranger")
    local _, why3 = Wishlist.Move(s, "P-1", 12, 5, 1, 100)
    T.Eq(why3, "not on it", "move of a stranger")
    T.Eq(Wishlist.Get(s, "P-1", 12).updatedAt, nil, "a refused change stores nothing")
    T.Eq(next(s), nil, "Get does not store")
    Wishlist.Add(s, "P-2", 12, 1, 100); Wishlist.Add(s, "P-1", 13, 2, 100); Wishlist.Add(s, "P-1", 12, 3, 100)
    Wishlist.Add(s, "P-1", 0, 9, 100); Wishlist.Settle(s, "P-1", 12)
    T.Eq(table.concat(Wishlist.Get(s, "P-1", 12).items, ","), "3", "a filled phase is not overwritten")
    local e = Wishlist.Export(s)
    T.Eq(#e, 3, "three lists")
    T.Eq(e[1].guid .. e[1].phaseId .. e[2].guid .. e[2].phaseId .. e[3].guid .. e[3].phaseId,
        "P-112P-113P-212", "sorted by guid then phase")
end)

T.Case("Wishlist: offspec and note are kept, cut at 120, exported only when set, adopted", function()
    local s = {}
    Wishlist.Add(s, "P-1", 12, 10, 100); Wishlist.Add(s, "P-1", 12, 20, 100)
    local _, why = Wishlist.SetItem(s, "P-1", 12, 99, { offspec = true }, 101)
    T.Eq(why, "not on it", "not on the list")
    T.True(Wishlist.SetItem(s, "P-1", 12, 10, { offspec = true, note = string.rep("n", 130) }, 102), "set")
    local x = Wishlist.Extra(Wishlist.Get(s, "P-1", 12), 10)
    T.Eq(#x.note, 120, "a long note is cut, not refused"); T.Eq(x.offspec, true, "offspec")
    T.Eq(Wishlist.Extra(Wishlist.Get(s, "P-1", 12), 20), nil, "no extras on 20")
    local e = Wishlist.Export(s)[1]
    T.Eq(e.items[1].offspec, true, "exported offspec"); T.Eq(#e.items[1].note, 120, "exported note")
    T.Eq(e.items[2].offspec, false, "unset offspec written as false"); T.Eq(e.items[2].note, "", "empty note written as blank")
    local t = {}
    T.True(Wishlist.Adopt(t, "P-1", 12, { updatedAt = 5, items = {
        { itemId = 7, rank = 1, offspec = true, note = "for tanking" }, { itemId = 8, rank = 2 } } }), "adopted")
    T.Eq(Wishlist.Extra(Wishlist.Get(t, "P-1", 12), 7).offspec, true, "adopt keeps offspec")
    T.Eq(Wishlist.Extra(Wishlist.Get(t, "P-1", 12), 7).note, "for tanking", "adopt keeps the note")
end)

T.Case("Wishlist: notes are cut by UTF-8 character, control characters stripped, ids must be whole", function()
    local s = {}
    Wishlist.Add(s, "P-1", 12, 10, 100)
    local note = string.rep("a", 119) .. "\195\169" .. string.rep("b", 5)
    Wishlist.SetItem(s, "P-1", 12, 10, { note = note }, 101)
    T.Eq(Wishlist.Extra(Wishlist.Get(s, "P-1", 12), 10).note, string.rep("a", 119) .. "\195\169", "119 + e-acute kept whole")
    Wishlist.SetItem(s, "P-1", 12, 10, { note = string.rep("a", 130) }, 102)
    T.Eq(#Wishlist.Extra(Wishlist.Get(s, "P-1", 12), 10).note, 120, "ASCII cut at 120")
    Wishlist.SetItem(s, "P-1", 12, 10, { note = "a\0b\ncd\127" }, 103)
    T.Eq(Wishlist.Extra(Wishlist.Get(s, "P-1", 12), 10).note, "abcd", "control characters stripped")
    local _, why = Wishlist.Add(s, "P-1", 12, 0 / 0, 104)
    T.Eq(why, "not an item", "NaN refused")
    _, why = Wishlist.Add(s, "P-1", 12, 1.5, 104)
    T.Eq(why, "not an item", "fraction refused")
    _, why = Wishlist.Add(s, "P-1", 12, -3, 104)
    T.Eq(why, "not an item", "negative refused")
    local t = {}
    Wishlist.Adopt(t, "P-1", 12, { updatedAt = 5, items = { { itemId = 3, rank = 1 }, { itemId = 0 / 0, rank = 1 },
        { itemId = 1, rank = 1 }, { itemId = 2, rank = 1 } } })
    T.Eq(table.concat(Wishlist.Get(t, "P-1", 12).items, ","), "3,1,2", "equal ranks keep their listed order")
end)

T.Case("UILoot.WishRows: one row per item in rank order, no boss is blank", function()
    local rows = ns.UILoot.WishRows({ items = { 30, 10 } }, { [10] = { n = "Helm", s = "HEAD" } },
        function(id) return id == 10 and "Boss A" or nil end)
    T.Eq(rows[1].rank, 1, "first rank"); T.Eq(rows[1].itemId, 30, "in list order")
    T.Eq(rows[2].boss, "Boss A", "boss from the tables")
    T.Eq(rows[1].boss, "", "no boss known is blank, not nil")
    T.Eq(rows[2].item.n, "Helm", "the item's data rides along")
    T.Eq(rows[1].offspec, false, "no extras: not offspec")
    T.Eq(rows[1].note, "", "no extras: blank note")
end)

T.Case("UILoot.WishRows: offspec and the note come from the list's extras", function()
    local list = { items = { 5, 6 }, extras = { [6] = { offspec = true, note = "for tanking" } } }
    local rows = ns.UILoot.WishRows(list, {}, nil)
    T.Eq(rows[1].offspec, false, "no extra")
    T.Eq(rows[2].offspec, true, "offspec")
    T.Eq(rows[2].note, "for tanking", "note")
    T.Eq(#ns.UILoot.WishRows({ items = {} }, {}, nil), 0, "an empty list is no rows")
end)

T.Case("Wishlist: clearing a note and offspec exports note = blank and offspec = false", function()
    local s = {}
    Wishlist.Add(s, "P-1", 12, 10, 100)
    Wishlist.SetItem(s, "P-1", 12, 10, { offspec = true, note = "x" }, 101)
    Wishlist.SetItem(s, "P-1", 12, 10, { offspec = false, note = "" }, 102)
    local row = Wishlist.Export(s)[1].items[1]
    T.Eq(row.offspec, false, "offspec cleared"); T.Eq(row.note, "", "note cleared")
end)

T.Case("Wishlist: Settle stamps updatedAt; Adopt skips a NaN rank", function()
    local s = {}
    Wishlist.Add(s, "P-1", 0, 5, 100)
    Wishlist.Settle(s, "P-1", 12, 500)
    T.Eq(Wishlist.Get(s, "P-1", 12).updatedAt, 500, "moved list stamped")
    T.True(Wishlist.Adopt({}, "P-1", 12, { updatedAt = 9, items = { { itemId = 1, rank = 0 / 0 }, { itemId = 2, rank = 1 } } }), "adopted")
end)
