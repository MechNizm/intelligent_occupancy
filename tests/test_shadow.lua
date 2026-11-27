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

-- the Insights report
local _, ins = mock.api("GET", "/api/insights")
T.ok(ins.shadow.active, "shadow active")
T.ok(ins.shadow.totals.pred >= 8, "the last 7 days in the report: " .. ins.shadow.totals.pred)
T.eq(#ins.shadow.days, 7, "a week of days")
local kit = nil
for _, r in ipairs(ins.shadow.rooms) do if r.name == "Hall" then kit = r end end
T.ok(kit and kit.main, "the hall is a main room")
T.ok(#ins.shadow.recent > 0, "recent decisions")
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
