-- Shadow mode: after three weeks of mornings in Record, the driver predicts, and is scored against what people do
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local SH = require("lib.shadow")

X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
X.mornings(mock, 15)
T.eq(mock.props_updated["Prediction Score"], "Shadow mode not run yet", "no score before Shadow")

local st = mock.api("PUT", "/api/mode", { mode = "Shadow" })
T.eq(st, 200, "Shadow mode on")
T.eq(mock.vars["MODE"], "Shadow", "MODE variable")
T.ok(mock.props_updated["Status"]:find("No lights are switched", 1, true), "Status says it switches nothing")

-- during a morning: after the landing and the hall, it expects the kitchen
local H = X.mornings(mock, 0)
local function weekday() while os.date("*t", mock.clock).wday == 1 or os.date("*t", mock.clock).wday == 7 do H.next_day() end end
weekday()   -- what's learned is weekday mornings
H.at(7, 30); H.motion(303); H.wait(2); H.light(204, 40); H.wait(8); H.motion(301)
T.eq(mock.vars["PREDICTED_ROOM"], "Kitchen", "predicts the kitchen")
H.wait(1); H.light(201, 80); H.wait(5); H.light(204, 0); H.wait(10); H.motion(302); H.wait(2); H.light(202, 100)
for _ = 1, 6 do H.wait(150); H.motion(302) end
H.wait(20); H.light(202, 0); H.wait(5); H.motion(301); H.wait(5); H.light(201, 0); H.wait(1200)
H.next_day()

X.mornings(mock, 9)   -- ten Shadow mornings in all
local sc = SH.score(S.L.model.shadow, mock.clock, 14)
T.eq(sc.totals.pred, 20, "two predictions a morning (landing+hall -> kitchen, hall+kitchen -> hall)")
T.eq(sc.totals.right, 20, "all right")
T.eq(sc.totals.moves, 30, "three moves a morning")
T.ok(sc.ready, "the gate for Auto passes")
T.eq(sc.totals.on_hit, 30, "it would have turned on the landing, hall and kitchen lights each morning, as people did")
T.eq(sc.totals.on_false, 0, "and nothing nobody wanted")
T.eq(sc.totals.on_miss, 0, "and missed none")
T.eq(sc.totals.early, 0, "never turned a room off too early")
T.ok(sc.totals.saved > 10 * 600, "the hall light, left on during breakfast, would have gone off sooner: " .. sc.totals.saved .. " s")

T.eq(sc.totals.unused, 0, "one room predicted each time, always right: none for nobody")
local w60
for _, w in ipairs(sc.whatif) do if w.level == 60 then w60 = w end end
T.ok(w60 and w60.pred == 20 and w60.right == 20 and w60.ready, "what if at 60%: the same as the settings")

-- what if: a hall where 6 of 10 moves go to the kitchen, 4 to the living room
do
  local m = { bands = { b = { moves = { hall = { kit = 6, liv = 4 } } } } }
  local c = { band = function() return "b" end, conf = 0.6, min_n = 10, levels = {}, path_level = function() return 0 end,
    thr = function() return 0.6 end }
  local s1, st1 = SH.new(), { days = {} }
  local t0 = mock.clock
  for i = 1, 30 do
    SH.move(s1, st1, m, c, nil, "land", "hall", t0 + i * 100)
    SH.move(s1, st1, m, c, "land", "hall", (i % 5 < 3) and "kit" or "liv", t0 + i * 100 + 10)   -- 18 kitchen, 12 living room
  end
  local r = SH.score(st1, t0 + 4000, 1)
  T.eq(r.totals.pred, 30, "at 60%: a prediction at each move from the hall"); T.eq(r.totals.right, 18, "right when they went to the kitchen")
  T.eq(r.totals.unused, 12, "the kitchen, predicted for nobody 12 times")
  T.ok(not r.ready, "60% right: not ready")
  local by = {}
  for _, w in ipairs(r.whatif) do by[w.level] = w end
  T.eq(by[80].pred, 0, "at 80%: no prediction")
  T.eq(by[50].pred, 30, "at 50%"); T.eq(by[50].right, 18, "at 50%: still only the kitchen")
  T.eq(by[40].right, 30, "at 40%: both rooms, always right"); T.eq(by[40].unused, 30, "but one room for nobody each time")
  T.ok(not by[40].ready, "1 room for nobody per prediction: the gate fails")
  T.ok(r.rooms[1].wasteful == false and r.rooms[1].low == true, "at the settings: too few right, not wasteful")
  T.ok(by[40].rooms[1].wasteful and not by[40].rooms[1].low, "at 40%: right enough, but wasteful")
  -- the what-if prediction ends when the room goes empty, as the real one does
  SH.move(s1, st1, m, c, nil, "land", "hall", t0 + 5000)
  T.ok(s1.whatif and s1.whatif.from == "hall", "what if pending")
  SH.leave(s1, st1, c, "hall", { on = {}, before = {}, lights = {} }, t0 + 5100)
  T.eq(s1.whatif, nil, "cleared when the hall is empty")
end

-- the gate: right enough and not wasteful
do
  local ok = select(3, SH.gate({ a = { pred = 30, right = 24, unused = 12 } }, 30))
  T.ok(ok, "80% right, 0.4 for nobody: passes")
  ok = select(3, SH.gate({ a = { pred = 30, right = 27, unused = 18 } }, 30))
  T.ok(not ok, "90% right but 0.6 for nobody: fails")
  ok = select(3, SH.gate({ a = { pred = 30, right = 27 } }, 30))
  T.ok(ok, "days from before 0.4.7 (no unused count) are judged on right only")
  ok = select(3, SH.gate({ a = { pred = 10, right = 10, unused = 0 } }, 10))
  T.ok(not ok, "too few predictions")
end

-- the Insights report
local _, ins = mock.api("GET", "/api/insights")
T.ok(ins.shadow.active, "shadow active")
T.ok(ins.shadow.totals.pred >= 8, "the last 7 days in the report: " .. ins.shadow.totals.pred)
T.eq(#ins.shadow.days, 7, "a week of days")
local kit = nil
for _, r in ipairs(ins.shadow.rooms) do if r.name == "Hall" then kit = r end end
T.ok(kit and kit.main, "the hall is a main room")
T.ok(#ins.shadow.recent > 0, "recent decisions")
T.eq(#ins.shadow.whatif, #SH.LEVELS, "a what-if row per level")
T.ok(ins.shadow.whatif[2].pred == ins.shadow.totals.pred and #ins.shadow.whatif[2].main > 0 and ins.shadow.whatif[2].ready == ins.shadow.ready, "60%: the same as the settings, with its main rooms")
T.eq(ins.shadow.gate.unused, 0.5, "the gate's limits in the report"); T.eq(ins.shadow.confidence, 60, "and the current setting")
local kinds = {}
for _, e in ipairs(ins.shadow.recent) do kinds[e.kind] = true end
T.ok(kinds.predict and kinds.right and kinds.on and kinds.off, "predict, right, on and off all reported")
T.ok(mock.props_updated["Prediction Score"]:find("100%%"), "Prediction Score property: " .. mock.props_updated["Prediction Score"])
T.eq(TestCondition("PREDICTION_SCORE", { VALUE = "70", LOGIC = "GREATER_THAN_OR_EQUAL" }), true, "conditional: score >= 70")
T.eq(mock.vars["PREDICTION_SCORE"], "100", "PREDICTION_SCORE variable")

-- a wrong prediction is counted as wrong
local s0 = SH.new()
local stats = { days = {} }
local ctx = { band = function() return "wd:morning" end, conf = 0.6, min_n = 10, levels = {}, path_level = function() return 0 end }
SH.move(s0, stats, S.L.model, ctx, nil, "land", "hall", mock.clock)
T.eq(s0.pending and s0.pending.rooms[1].room, "kit", "expects the kitchen")
SH.move(s0, stats, S.L.model, ctx, "land", "hall", "liv", mock.clock + 10)
local w = SH.score(stats, mock.clock + 10, 1).totals
T.eq(w.pred, 1, "one prediction"); T.eq(w.right, 0, "wrong")

-- settings: confidence and path levels, from the page and from Composer
local st2, r2 = mock.api("PUT", "/api/learning/settings", { auto = { confidence = 99 } })
T.eq((mock.api("PUT", "/api/learning/settings", { auto = { confidence = 5 } })), 400, "below 10%: out of range")
T.eq((mock.api("PUT", "/api/learning/settings", { auto = { confidence = 20 } })), 200, "20%: allowed (from 0.4.7)")
T.eq(st2, 400, "confidence out of range"); T.ok(r2.error:find("Prediction Confidence", 1, true), "names the setting")
mock.api("PUT", "/api/learning/settings", { auto = { confidence = 80, path_night = 5 } })
T.eq(Properties["Prediction Confidence (%)"], "80", "property follows the page")
Properties["Path Level (Evening)"] = "55"; OnPropertyChanged("Path Level (Evening)")
local _, ins2 = mock.api("GET", "/api/insights")
T.eq(ins2.auto.path_evening, 55, "page follows the property"); T.eq(ins2.auto.path_night, 5, "night path level")

-- a restart keeps Shadow mode and its scores
OnDriverDestroyed()
mock.boot()
T.eq(mock.vars["MODE"], "Shadow", "still Shadow after a restart")
T.ok(SH.score(S.L.model.shadow, mock.clock, 14).totals.pred >= 20, "scores kept")
-- back to Record: no prediction shown, learning goes on
mock.api("PUT", "/api/mode", { mode = "Record" })
T.eq(mock.vars["PREDICTED_ROOM"], "", "no prediction in Record")
T.ok(S.L.tracker ~= nil, "still learning")
return T.n
