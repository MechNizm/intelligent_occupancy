-- Record mode end to end: a household's weekday mornings for two weeks, through the real driver
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")
local MD = require("lib.model")

X.project(mock)
-- Monday 2 Nov 2026, 06:00 local time
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()
T.eq(mock.vars["MODE"], "Setup", "starts in Setup")

-- Record can't start before the checks pass
local st, r = mock.api("PUT", "/api/mode", { mode = "Record" })
T.eq(st, 409, "refused with an empty plan"); T.ok(r.error:find("setup checks", 1, true), "says why")
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
T.eq(mock.dyn[1000], "Hall Occupied", "room events added"); T.eq(mock.dyn[1001], "Hall Vacant", "and vacant")
T.eq(mock.vars["Kitchen Occupied"], "0", "room variable")
st = mock.api("PUT", "/api/mode", { mode = "Record" })
T.eq(st, 200, "Record starts once the checks pass")
T.eq(mock.vars["MODE"], "Record", "MODE variable"); T.eq(mock.props_updated["Mode"], "Record", "Mode property")
T.eq(mock.count_event("Mode Changed"), 1, "Mode Changed fired")

local H = X.mornings(mock, 15)   -- three weeks of weekdays (counts fade, so ten mornings are worth about eight)
local at, wait, motion, light = H.at, H.wait, H.motion, H.light

local m = S.L.model
local key = "wd:morning"
local nx = MD.next_rooms(m, key, nil, "land")
T.eq(nx[1].room, "hall", "from the landing they go to the hall")
local nh = MD.next_rooms(m, key, "land", "hall")
T.eq(nh[1].room, "kit", "landing then hall leads to the kitchen")
T.ok(nh[1].p > 0.9, "almost always: " .. nh[1].p)
local links = MD.links(m, key, "kit")
local k = nil
for _, x in ipairs(links) do if x.light == 202 then k = x end end
T.ok(k and k.linked, "kitchen light linked to the kitchen on weekday mornings")
T.eq(k.level, 100, "at 100%")
local hl = nil
for _, x in ipairs(MD.links(m, key, "hall")) do if x.light == 201 then hl = x end end
T.ok(hl and hl.p > 0.4, "hall light turned on in the hall")
local timer, learned = MD.timer(m, "kit", key, 120, 1800, 300)
T.ok(learned, "kitchen vacancy timer learned")
T.ok(timer >= 120 and timer <= 300, "about the 2.5 minute gaps: " .. timer)
T.eq(MD.timer(m, "liv", key, 120, 1800, 300), 300, "a room with no data uses the default")
T.eq(m.devices["202"].state, "ready", "kitchen light learned (Ready)")
T.ok(mock.count_event("Device Ready") >= 1, "Device Ready fired")
T.ok(mock.count_event("Kitchen Occupied") >= 15 and mock.count_event("Kitchen Vacant") >= 15, "room events fired every morning")
T.ok(mock.count_event("Home Vacant") >= 15, "home vacant every morning")
T.eq(mock.vars["HOME_OCCUPIED"], "0", "nobody home now")

-- the event log, and who changed each light
local LG = require("lib.evlog")
local files = LG.files()
T.eq(#files, 15, "one log file a day")
local evs = LG.read(files[1])
local persons = 0
for _, e in ipairs(evs) do if e.l and e.w == "person" then persons = persons + 1 end end
T.eq(persons, 6, "six light changes a morning, all by a person")
-- a scene: two lights at once
at(19, 0); motion(301); wait(2)
mock.set_var(203, 1001, "60"); mock.set_var(202, 1001, "60"); mock.advance(3)
-- the app from away: no motion for an hour, then a light
wait(3600); light(204, 100); light(204, 0)
local recent = S.L.log.recent
local who = {}
for _, e in ipairs(recent) do if e.l then who[e.l .. ":" .. e.v] = e.w end end
T.eq(who["203:60"], "scene", "two lights at once: scene")
T.eq(who["202:60"], "scene", "both of them")
T.eq(who["204:100"], "quiet", "no motion for an hour: quiet")

-- the Insights page
local _, ins = mock.api("GET", "/api/insights")
T.eq(ins.mode, "Record", "insights mode")
T.ok(ins.progress.visits >= 30, "visits counted: " .. ins.progress.visits)
local kit
for _, x in ipairs(ins.rooms) do if x.id == "kit" then kit = x end end
T.ok(kit and kit.share > 0.9, "kitchen known on weekday mornings")
T.ok(#ins.routes > 0 and ins.routes[1].n > 5, "routes listed")
T.ok(#ins.recent > 0, "recent events")
T.ok(mock.props_updated["Learning Progress"]:find("%%"), "Learning Progress property: " .. tostring(mock.props_updated["Learning Progress"]))

-- saved, and back after a restart
wait(700)
T.ok(mock.files["model.json"] and mock.files["model.json"]:find('"wd:morning"', 1, true), "model saved to its file")
OnDriverDestroyed()
mock.boot()
T.eq(mock.vars["MODE"], "Record", "still recording after a restart")
T.eq(mock.count_event("Mode Changed"), 1, "no Mode Changed for a restart")
T.eq(MD.next_rooms(S.L.model, key, "land", "hall")[1].room, "kit", "the model came back")

-- relearn from history: the same answers from the log alone
local before = MD.next_rooms(S.L.model, key, "land", "hall")[1].n
S.relearn()
mock.advance(2)
T.ok(S.L.relearn == nil, "relearn finished")
local after = MD.next_rooms(S.L.model, key, "land", "hall")
T.eq(after[1].room, "kit", "relearned: landing, hall, kitchen")
T.ok(math.abs(after[1].n - before) < before * 0.6 + 1, "about as many samples (older ones weigh less): " .. after[1].n .. " vs " .. before)

-- forgetting
mock.api("POST", "/api/learning/forget", { room = "kit" })
T.eq(#MD.links(S.L.model, key, "kit"), 0, "kitchen forgotten")
T.eq(MD.next_rooms(S.L.model, key, "land", "hall")[1] and MD.next_rooms(S.L.model, key, "land", "hall")[1].room or "none", "none", "and the moves into it")
T.eq((mock.api("POST", "/api/learning/forget", {})), 400, "must say which")

-- an unreadable model isn't saved over
mock.persist["model"] = "{broken"; mock.files["model.json"] = "{broken"
mock.boot()
local _, s = mock.api("GET", "/api/state")
T.ok(#s.issues == 1 and s.issues[1]:find("learned model", 1, true), "reported to the page")
wait(700)
T.eq(mock.files["model.json"], "{broken", "not overwritten")
T.ok(mock.props_updated["Model Saved"]:find("Couldn't read", 1, true), "Model Saved says so")
S.relearn(); mock.advance(2)
T.ok(mock.files["model.json"]:find('"bands"', 1, true), "relearning replaces it")

-- programming: conditionals and commands
T.eq(TestCondition("MODE_IS", { VALUE = "Record", LOGIC = "EQUAL" }), true, "Mode is Record")
T.eq(TestCondition("MODE_IS", { VALUE = "Setup", LOGIC = "EQUAL" }), false, "Mode is not Setup")
T.eq(TestCondition("LEARNING_PROGRESS", { VALUE = "0", LOGIC = "GREATER_THAN" }), true, "learning progress > 0")
ExecuteCommand("SET_MODE", { Mode = "Setup" })
T.eq(mock.vars["MODE"], "Setup", "Set Mode command")
ExecuteCommand("FORGET_ALL_LEARNING", { Confirm = "no" })
T.ok(next(S.L.model.bands) ~= nil, "Forget All needs Confirm = FORGET")
ExecuteCommand("FORGET_ALL_LEARNING", { Confirm = "FORGET" })
T.ok(next(S.L.model.bands) == nil, "forgotten")

-- in Setup nothing is recorded
local n0 = S.L.log.today_n
motion(301)
T.eq(S.L.log.today_n, n0, "nothing logged in Setup")

-- renaming a room keeps its events (same ids); deleting it deletes them
local p = X.plan(); p.rooms[2].name = "Kitchen and Dining"
mock.api("PUT", "/api/floorplan", { floorplan = p, force = true })
T.eq(mock.dyn[1002], "Kitchen and Dining Occupied", "renamed in place")
T.eq(mock.vars["Kitchen and Dining Occupied"], "0", "variable renamed")
table.remove(p.rooms, 3)
mock.api("PUT", "/api/floorplan", { floorplan = p, force = true })
T.eq(mock.dyn[1004], nil, "living room's events deleted")
T.eq(mock.dyn[1002], "Kitchen and Dining Occupied", "the others kept")

-- New Device Found: a light added to the project later
mock.add_light(205, "Porch Light", "Porch", 0)
ExecuteCommand("LUA_ACTION", { ACTION = "REFRESH_DEVICES" }); S.check_new_devices()
T.eq(mock.count_event("New Device Found"), 1, "a new light in the project")
S.check_new_devices()
T.eq(mock.count_event("New Device Found"), 1, "only once")
return T.n
