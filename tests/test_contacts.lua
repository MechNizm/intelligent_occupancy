-- Contact sensors: a door reed on the toilet door, and a contact on a pantry door
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local LG = require("lib.evlog")

local function rect(x, y, w, h) return { { x, y }, { x + w, y }, { x + w, y + h }, { x, y + h } } end
X.project(mock)
mock.add_light(205, "Toilet Light", "Toilet", 0)
mock.add_contact(401, "Toilet Door", "Toilet", "1")
mock.add_contact(402, "Pantry Door", "Kitchen", "1")
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()

-- found, watched, shown as closed
local _, s = mock.api("GET", "/api/state")
local c = T.has(s.devices, function(d) return d.id == 401 end, "the door reed is found")
T.eq(c.kind, "contact", "as a contact sensor"); T.eq(c.vars.state, 1000, "its STATE variable")
T.eq(s.live["401"].open, false, "closed")
mock.set_var(401, 1000, "0")
local _, l = mock.api("GET", "/api/live")
T.eq(l.live["401"].open, true, "open when STATE goes to 0")
mock.set_var(401, 1000, "1")
T.ok(mock.props_updated["Devices"]:find("2 contact sensors (0 placed)", 1, true), "counted in the Devices property")

-- on the plan: the toilet (no motion sensor) behind a door with the reed on it; a pantry with a contact in it
local plan = X.plan()
table.insert(plan.rooms, { id = "wc", floor = "f1", name = "Toilet", type = "bathroom", points = rect(0, 8.15, 3, 2) })
table.insert(plan.rooms, { id = "pan", floor = "f1", name = "Pantry", type = "other", points = rect(8.15, 0, 1.5, 2) })
table.insert(plan.openings, { id = "o4", type = "door", floor = "f1", x = 1.5, y = 8.07, rooms = { "hall", "wc" } })
table.insert(plan.openings, { id = "o5", type = "door", floor = "f1", x = 8.07, y = 1, rooms = { "kit", "pan" } })
table.insert(plan.devices, { id = 205, kind = "light", floor = "f1", x = 1.5, y = 9, room = "wc" })
table.insert(plan.devices, { id = 401, kind = "contact", floor = "f1", x = 1.5, y = 8.1, opening = "o4" })
table.insert(plan.devices, { id = 402, kind = "contact", floor = "f1", x = 8.6, y = 1, room = "pan" })
local st, r = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
T.eq(st, 200, "saved")
local rc = T.has(r.floorplan.devices, function(d) return d.id == 401 end, "kept")
T.eq(rc.opening, "o4", "on the toilet door")
T.ok(r.checks.ready, "the toilet, watched through its door reed, isn't a problem: " .. ((r.checks.blocks[1] or {}).text or ""))
T.eq(r.checks.counts.contacts, 2, "two contacts placed")

-- recording: through the hall into the toilet, the door opens; out again, it opens again
mock.api("PUT", "/api/mode", { mode = "Record" })
local H = X.mornings(mock, 0)
local function door(id) mock.set_var(id, 1000, "0"); H.wait(3); mock.set_var(id, 1000, "1") end
H.at(9, 0); H.motion(301); H.wait(5)
door(401)
T.eq(mock.vars["Toilet Occupied"], "1", "the door opened from the hall: in the toilet")
T.eq(mock.vars["LAST_ROOM"], "Toilet", "last room the toilet")
H.wait(300)
T.eq(mock.vars["Toilet Occupied"], "1", "still in there five minutes on (no sensor to time out)")
door(401)
T.eq(mock.vars["Toilet Occupied"], "0", "the door again: they've come out")
T.eq(mock.vars["LAST_ROOM"], "Hall", "back in the hall")
local m = S.L.model.bands["wd:morning"].moves
T.ok(m.hall and m.hall.wc and m.hall.wc > 0, "hall -> toilet learned")
T.ok(m.wc and m.wc.hall and m.wc.hall > 0, "toilet -> hall learned")

-- the pantry: its door open counts like motion in the pantry
H.wait(600)
mock.set_var(402, 1000, "0")
T.eq(mock.vars["Pantry Occupied"], "1", "pantry door open: someone in the pantry")
H.wait(20); mock.set_var(402, 1000, "1"); H.wait(400)
T.eq(mock.vars["Pantry Occupied"], "0", "closed, and still for its vacancy time: empty")

-- the log has the contacts' events
S.tag_lights(true); LG.flush(S.L.log)
local n = 0
for _, f in ipairs(LG.files()) do for _, e in ipairs(LG.read(f)) do if e.c then n = n + 1 end end end
T.ok(n >= 6, "contact opens and closes logged: " .. n)
-- a reed that reports the other way round
plan.devices[#plan.devices - 1].invert = true
mock.api("PUT", "/api/floorplan", { floorplan = plan, force = true })
local _, l2 = mock.api("GET", "/api/live")
T.eq(l2.live["401"].open, true, "inverted: STATE 1 reads as open")
-- the Composer property adds one the project search doesn't find
mock.devices[499] = { c4i = "other.c4i", name = "Garage Door", vars = { [1000] = { name = "STATE", value = "1" } } }
Properties["Contact Sensors"] = "499"; OnPropertyChanged("Contact Sensors")
local _, s3 = mock.api("GET", "/api/state")
T.has(s3.devices, function(d) return d.id == 499 and d.kind == "contact" end, "selected in Composer")
return T.n
