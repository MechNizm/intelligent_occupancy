-- Motion sensors' hold times: a battery sensor that holds for 45 s and a wired sensor that clears in a couple of
-- seconds; learned per sensor, used to date the clear, and settable by hand on the floorplan
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local MD = require("lib.model")
local TR = require("lib.tracker")

-- ---- the model learns a hold time from how long motions last ----
local m = MD.new(0)
-- (earlier motions fade, so 20 counted takes 26 motions)
for i = 1, 25 do MD.hold_add(m, 301, 45 + (i % 4) * 20, i) end
local h, n = MD.hold(m, 301)
T.eq(h, nil, "too few motions: not known yet"); T.ok(n > 19 and n < 20, "counted, faded: " .. n)
MD.hold_add(m, 301, 47, 26)
h, n = MD.hold(m, 301)
T.eq(h, 45, "a battery sensor: 45 s"); T.ok(n >= MD.HOLD_SAMPLES, "from enough motions")
for i = 1, 30 do MD.hold_add(m, 302, i % 3 == 0 and 600 or 2 + (i % 2), i) end
T.eq(MD.hold(m, 302), 2, "a wired sensor: 2 s, however long some motions last")
for i = 1, 400 do MD.hold_add(m, 303, 30, i) end
local tot = 0
for _, v in pairs(m.devices["303"].held) do tot = tot + v end
T.ok(tot <= 50.01, "counts stay bounded: " .. tot)
for i = 1, 120 do MD.hold_add(m, 303, 90, i) end
T.eq(MD.hold(m, 303), 90, "a timeout changed to 90 s is followed")

-- ---- the tracker ----
local fp = X.plan()
local function tracker(holds, sink)
  local timer = function() return 120 end
  return TR.new(fp, sink or {}, timer, {}, function(s) return holds[s] end)
end

-- a battery sensor: motion at 0, cleared at 50 (it last saw someone at 5)
local got = {}
local tr = tracker({ [301] = 45 }, { hold = function(s, sec) got[#got + 1] = { s, sec } end,
  occupied = function(r, on, t) got[r .. (on and "+" or "-")] = t end })
TR.motion(tr, 0, 301, true)
TR.motion(tr, 50, 301, false)
T.eq(#got, 1, "reports how long the motion lasted"); T.eq(got[1][2], 50, "50 s")
T.eq(tr.last.hall, 5, "the clear counts as motion 45 s before")
TR.tick(tr, 120); T.eq(tr.occupied.hall, true, "still occupied 115 s after it last saw someone")
TR.tick(tr, 126); T.eq(tr.occupied.hall, false, "empty after the room's 120 s: from the motion, not the clear")
T.eq(got["hall-"], 126, "vacant at 126 (171 before hold times)")

-- not before the motion started: a sensor whose hold is longer than this motion
tr = tracker({ [301] = 45 })
TR.motion(tr, 100, 301, true); TR.motion(tr, 130, 301, false)
T.eq(tr.last.hall, 100, "no earlier than the start")

-- a wired sensor clears in 3 s: hardly any change
tr = tracker({ [301] = 2 })
TR.motion(tr, 0, 301, true); TR.motion(tr, 3, 301, false)
T.eq(tr.last.hall, 1, "2 s before the clear")

-- not known yet: the clear itself, as before
tr = tracker({})
TR.motion(tr, 0, 301, true); TR.motion(tr, 50, 301, false)
T.eq(tr.last.hall, 50, "unknown hold: the clear")

-- still gaps are measured from when it last saw someone
local gaps = {}
tr = tracker({ [301] = 45 }, { still = function(r, gap) gaps[#gaps + 1] = gap end })
TR.motion(tr, 0, 301, true); TR.motion(tr, 50, 301, false); TR.motion(tr, 80, 301, true)
T.eq(gaps[1], 75, "75 s still (30 s before hold times)")

-- moves: 40 s in the hall (one report: a battery sensor holds) then into the kitchen, while the hall still holds
local moves = {}
tr = tracker({ [301] = 45, [302] = 45 }, { move = function(prev, from, to) moves[#moves + 1] = from .. ">" .. to end })
TR.motion(tr, 0, 301, true)
TR.motion(tr, 40, 302, true)
T.eq(moves[1], "hall>kit", "a move, though the hall's report was 40 s before")
-- and the move window still runs from the clear, as before hold times (a wired sensor: 28 s after the clear)
moves = {}
tr = tracker({ [301] = 4, [302] = 4 }, { move = function(prev, from, to) moves[#moves + 1] = from .. ">" .. to end })
TR.motion(tr, 0, 302, true); TR.motion(tr, 4, 302, false)
TR.motion(tr, 32, 301, true)
T.eq(moves[1], "kit>hall", "28 s after the clear is still a move")
-- a sensor stuck on for over 10 minutes doesn't make every motion next door a move
moves = {}
tr = tracker({}, { move = function(prev, from, to) moves[#moves + 1] = from .. ">" .. to end })
TR.motion(tr, 0, 301, true)
TR.motion(tr, 700, 302, true)
T.eq(#moves, 0, "no move from a sensor stuck on")
T.eq(tr.occupied.hall, true, "but its room stays occupied while it shows motion")

-- set by hand on the floorplan: wins over the learned one
fp.devices[5].hold = 0
tr = tracker({ [301] = 45 })
TR.motion(tr, 0, 301, true); TR.motion(tr, 50, 301, false)
T.eq(tr.last.hall, 50, "the floorplan's hold (0 s) wins")
fp.devices[5].hold = nil

-- a contact in a room counts like motion, with no hold
local fp2 = X.plan()
fp2.devices[#fp2.devices + 1] = { id = 401, kind = "contact", floor = "f1", x = 4, y = 6, room = "liv" }
got = {}
tr = TR.new(fp2, { hold = function(s, sec) got[#got + 1] = s end }, function() return 120 end, {}, function() return 45 end)
TR.contact(tr, 0, 401, true); TR.contact(tr, 50, 401, false)
T.eq(#got, 0, "a contact has no hold time"); T.eq(tr.last.liv, 50, "its close is the time")

-- ---- through the driver ----
X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 9, min = 0, sec = 0 })
mock.boot()
local plan = X.plan()
plan.devices[6].hold = 45.4                 -- the kitchen sensor set by hand
plan.devices[7].hold = 9999                 -- out of range: learned
mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
T.eq(S.fp.devices[6].hold, 45, "a hold set by hand is kept, in whole seconds")
T.eq(S.fp.devices[7].hold, require("lib.json").null, "out of range: learned")
T.eq(mock.api("PUT", "/api/mode", { mode = "Record" }), 200, "recording")

-- the hall sensor: a battery sensor (50 s motions), learned after about 26 (earlier ones fade)
for _ = 1, 30 do
  mock.set_var(301, 1000, "0"); mock.jump(50); mock.set_var(301, 1000, "1"); mock.jump(400); S._internal.learn_tick()
end
T.eq(MD.hold(S.L.model, 301), 50, "the hall sensor's hold learned through the driver")
local _, st = mock.api("GET", "/api/state")
local hall
for _, d in ipairs(st.devices) do if d.id == 301 then hall = d end end
T.ok(hall and hall.held, "shown to the Setup page"); T.eq(hall.held.s, 50, "50 s"); T.ok(hall.held.n >= MD.HOLD_SAMPLES, "from enough motions: " .. hall.held.n)
T.eq(hall.held.need, MD.HOLD_SAMPLES, "and how many it needs")
mock.set_var(301, 1000, "0"); mock.jump(60); mock.set_var(301, 1000, "1")
T.eq(S.L.tracker.last.hall, mock.clock - 50, "the live tracker uses it")

-- Forget all learning keeps it (it's the sensor's, not the household's)
mock.api("POST", "/api/learning/forget", { all = true })
T.eq(MD.hold(S.L.model, 301), 50, "kept by Forget all")
T.eq(S.L.model.devices["301"].state, "learning", "while the sensor's learning starts again")

-- Relearn from a log shorter than the learning keeps it too
local done = false
local started = S.relearn(function() done = true end)
T.ok(started, "relearn started")
-- (its 50 ms steps run without moving the clock off whole seconds, as the controller's clock is)
for _ = 1, 50 do
  if done then break end
  for _, x in ipairs(mock.timers) do if x.active and not x.rep then x.due = mock.clock end end
  mock.advance(0)
end
T.ok(done, "relearned")
T.eq(MD.hold(S.L.model, 301), 50, "kept by Relearn")

return T.n
