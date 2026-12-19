-- A sensor covering more than one room (0.6.17): motion counts in every room it covers, so each room's lights come
-- on and stay on; only the room it chose is used for moves, and a room occupied only that way isn't learned from
local T = require("t")
local X = require("fixtures")
local TR = require("lib.tracker")

-- fixtures: 301 sees the hall, 302 the kitchen and the living room (kitchen first); lights 202 kitchen, 203 living room
local fp = X.plan()
local function tracker(sink) return TR.new(fp, sink or {}, function() return 120 end, {}, function() return 2 end) end

local moves, left = {}, {}
local tr = tracker({ move = function(p, from, to) moves[#moves + 1] = from .. ">" .. to end,
  leave = function(room, v) left[room] = v end })
-- in the hall, then 302: it chooses the kitchen (next to the hall), and the living room is occupied too
TR.motion(tr, 0, 301, true); TR.motion(tr, 2, 301, false)
TR.motion(tr, 10, 302, true)
T.eq(tr.chosen[302], "kit", "chose the kitchen")
T.eq(tr.occupied.kit, true, "kitchen occupied"); T.eq(tr.occupied.liv, true, "living room occupied too")
T.eq(#moves, 1, "one move"); T.eq(moves[1], "hall>kit", "hall to kitchen only")
T.eq(tr.visit.liv.shared, true, "the living room's visit is marked shared"); T.eq(tr.visit.kit.shared, nil, "the kitchen's isn't")

-- a sensor still showing motion keeps both rooms occupied
TR.tick(tr, 500)
T.eq(tr.occupied.kit, true, "kitchen kept"); T.eq(tr.occupied.liv, true, "living room kept while 302 shows motion")

-- cleared: both rooms time out from when it last saw someone
TR.motion(tr, 600, 302, false)
TR.tick(tr, 700); T.eq(tr.occupied.liv, true, "still occupied 100 s after")
TR.tick(tr, 730)
T.eq(tr.occupied.kit, false, "kitchen empty after its timer"); T.eq(tr.occupied.liv, false, "living room empty too")
T.ok(left.liv and left.liv.shared, "the living room's visit ends shared (not learned from)")

-- a retrigger: a room still occupied is kept on by the shared sensor's next motion
tr = tracker()
TR.motion(tr, 0, 302, true); TR.motion(tr, 2, 302, false)
TR.tick(tr, 100)
TR.motion(tr, 110, 302, true); TR.motion(tr, 112, 302, false)
TR.tick(tr, 200)
T.eq(tr.occupied.liv, true, "the living room stays occupied: 302's motion at 110 counts there")
T.eq(tr.last.liv, 110, "from that motion")

-- someone turning a light on in a room occupied only this way: someone is in there, so the visit counts
tr = tracker()
TR.motion(tr, 0, 302, true)
T.eq(tr.visit.liv.shared, true, "shared")
TR.light(tr, 5, 203, 100, 0, "person")
T.eq(tr.visit.liv.shared, nil, "a light switched on there: a real visit")

-- (0.6.20) a room left dark by hand: for a minute, motion it only shares with the room next door (them walking out)
-- doesn't bring it back; after that it does, and motion counted in it does straight away
tr = tracker()
TR.motion(tr, 0, 302, true); TR.motion(tr, 2, 302, false)
TR.vacate(tr, "liv", 10, 20)
T.eq(tr.occupied.liv, false, "left dark")
TR.motion(tr, 30, 302, true); TR.motion(tr, 32, 302, false)
T.eq(tr.chosen[302], "kit", "302 chose the kitchen"); T.eq(tr.occupied.liv, false, "the living room isn't brought back in the minute")
TR.motion(tr, 80, 302, true); TR.motion(tr, 82, 302, false)
T.eq(tr.occupied.liv, true, "after it, shared motion counts there again")

return T.n
