-- The learning report (Composer action): one line of JSON per room, sensor and light, written to the Lua Output
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")

X.project(mock)
mock.add_sensor(305, "Bathroom Motion", "Bathroom", "1")   -- in the project, not on the plan
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
X.mornings(mock, 3)

local lines = S.report()
local rows = {}
for _, l in ipairs(lines) do local x = J.decode(l); T.ok(type(x) == "table", "each line is JSON: " .. l:sub(1, 60)); rows[#rows + 1] = x end
T.eq(rows[1].report, "intelligent-occupancy", "header first"); T.eq(rows[1].mode, "Record", "the mode")
local function find(k, v) for _, x in ipairs(rows) do if x[k] == v then return x end end end
local hall = find("room", "hall")
T.ok(hall and hall.visits >= 5, "hall visits: " .. tostring(hall and hall.visits))
T.ok(hall.visits_by_band["wd:morning"] ~= nil, "by band")
T.eq(hall.sensors[1], 301, "the hall's sensor")
T.eq(hall.auto.automation, "full", "the room's Automation")
T.ok(type(hall.links) == "table", "the hall's learned lights")
local any
for _, r in ipairs(rows) do for _, x in ipairs(r.links or {}) do if x.band == "wd:morning" and x.n > 0 then any = x end end end
T.ok(any and any.name and any.p and any.linked ~= nil and any.programmed ~= nil, "a learned light, with its share and visits")
local s302 = find("sensor", 302)
T.ok(s302.motions_7d >= 18, "kitchen sensor motions in 7 days: " .. s302.motions_7d)
T.eq(#s302.covers, 2, "covers kitchen and living room")
T.ok(find("light", 202), "lights listed")
local np = find("not_placed", nil) or {}
for _, x in ipairs(rows) do if x.not_placed then np = x.not_placed end end
T.eq(np[1] and np[1].name, "Bathroom Motion", "a sensor that isn't on the plan")
T.eq(rows[#rows]["end"], true, "end line")
-- the action prints it all
local printed = {}
local old = print
print = function(s) printed[#printed + 1] = tostring(s) end
ACTIONS_RUN = ExecuteCommand("LUA_ACTION", { ACTION = "LEARNING_REPORT" })
print = old
T.ok(#printed >= #lines + 2, "printed: " .. #printed)
T.ok(printed[1]:find("copy from here", 1, true), "starts with a marker")
return T.n
