-- Extract fans (0.6.0): a light driver, a relay or an Experience button chosen as a fan; the fan dwell keeps a
-- bathroom occupied while its fan runs; the run-on turns the fan off once the room has been empty long enough
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local FN = require("lib.fans")

-- lib/fans.lua on its own
T.eq(FN.dwell({ id = "b", fan_dwell = 30 }, { { id = 1, room = "b", on = true } }), 1800, "fan running: 30 min")
T.eq(FN.dwell({ id = "b", fan_dwell = 30 }, { { id = 1, room = "b", on = false } }), 0, "fan off: none")
T.eq(FN.dwell({ id = "b", fan_dwell = 30 }, { { id = 1, room = "x", on = true } }), 0, "a fan in another room: none")
T.eq(FN.dwell({ id = "b" }, { { id = 1, room = "b", on = true } }), 0, "no fan dwell set: none")
do
  local st, offs = FN.new(), {}
  local E = { on = true, occ = false, may = true }
  local env = { fans = function() return { { id = 7, room = "b", on = E.on } } end, room = function() return { id = "b", fan_runon = 10 } end,
    occupied = function() return E.occ end, may_off = function() return E.may end, off = function(f, m) offs[#offs + 1] = m end }
  FN.tick(st, env, 1000)
  FN.tick(st, env, 1000 + 599)
  T.eq(#offs, 0, "not before the run-on")
  E.occ = true; FN.tick(st, env, 1000 + 601)
  T.eq(#offs, 0, "someone back in: the run-on starts again")
  E.occ = false; FN.tick(st, env, 2000); FN.tick(st, env, 2600)
  T.eq(offs[1], 10, "off after 10 min empty")
  E.may = false; FN.tick(st, env, 3000); FN.tick(st, env, 4000)
  T.eq(#offs, 1, "not while it may not turn things off")
end

-- through the driver: a bathroom off the hall, with its own sensor and a fan on a light driver
X.project(mock)
mock.add_light(205, "Bathroom Fan", "Bathroom", 0)
mock.add_sensor(304, "Bathroom Motion", "Bathroom", "1")
mock.devices[601] = { c4i = "relaysingle_relay_c4.c4i", name = "Ensuite Fan Relay", room = "Ensuite", vars = { [1000] = { name = "STATE", value = "0" } } }
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()

local st, r = mock.api("GET", "/api/project/devices?for=fan")
local names = {}
for _, d in ipairs(r.devices) do names[d.name] = d end
T.ok(names["Bathroom Fan"] ~= nil, "lights are listed when choosing a fan")
T.ok(names["Ensuite Fan Relay"] ~= nil, "and other devices")
_, r = mock.api("GET", "/api/project/devices")
names = {}
for _, d in ipairs(r.devices) do names[d.name] = d end
T.ok(names["Bathroom Fan"] == nil, "but not when choosing a door device")

st = mock.api("PUT", "/api/fans", { fans = { { id = 205, var = "LIGHT_LEVEL", type = "light", name = "Bathroom Fan" }, { id = 601, var = "STATE", type = "relay", off = "OPEN; rm" } } })
T.eq(st, 200, "fans saved")
T.eq(S.settings.fans[1].off, "OFF", "a light's off command"); T.eq(S.settings.fans[2].off, "OPENrm", "only letters, digits, _ and - are kept")
local _, s = mock.api("GET", "/api/state")
local kinds = {}
for _, d in ipairs(s.devices) do if d.id == 205 then kinds[#kinds + 1] = d.kind end end
T.eq(#kinds, 1, "the fan's light is listed once"); T.eq(kinds[1], "fan", "as a fan, not a light")

local plan = X.plan()
table.insert(plan.rooms, { id = "bath", floor = "f1", name = "Bathroom", type = "bathroom", color = "#88aacc",
  points = { { 0, 8 }, { 3, 8 }, { 3, 11 }, { 0, 11 } }, fan_dwell = 30, fan_runon = 10 })
table.insert(plan.openings, { id = "o4", type = "door", floor = "f1", x = 1.5, y = 8, rooms = { "hall", "bath" } })
table.insert(plan.devices, { id = 304, kind = "sensor", floor = "f1", x = 1.5, y = 9.5, radius = 2, covers = { "bath" } })
table.insert(plan.devices, { id = 205, kind = "fan", floor = "f1", x = 1, y = 10, room = "bath" })
-- placed as a light too: that light isn't a light now
table.insert(plan.devices, { id = 205, kind = "light", floor = "f1", x = 2, y = 10, room = "bath" })
mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
local blocked = false
for _, b in ipairs(S.checks.blocks) do if b.device == 205 and b.text:find("placed as the fan", 1, true) then blocked = true end end
T.ok(blocked, "a light chosen as a fan can't stay on the plan as a light")
table.remove(plan.devices)
plan.rev = S.fp.rev
T.eq((mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = S.fp.rev })), 200, "plan saved")
T.eq(S.fp.rooms[5].fan_dwell, 30, "fan dwell kept"); T.eq(S.fp.rooms[5].fan_runon, 10, "fan run-on kept")
T.ok(S.checks.ready, "ready: " .. S.checks.summary)
T.eq(S.L and S.L.tracker, nil, "(not recording yet)")

mock.api("PUT", "/api/mode", { mode = "Record" })
T.ok(S.L.tracker.rooms_of[205] == nil, "the fan isn't one of the bathroom's lights")
local base = S.L.tracker.timer("bath", mock.clock)
T.ok(base < 1800, "fan off: the usual vacancy time (" .. base .. " s)")
mock.set_var(205, 1001, "100")
local _, lv = mock.api("GET", "/api/live")
T.eq(lv.live["205"].on, true, "the fan is running")
T.eq(S.L.tracker.timer("bath", mock.clock), 1800, "fan running: 30 min")
mock.set_var(205, 1001, "0")
T.eq(S.L.tracker.timer("bath", mock.clock), base, "fan off again")

-- Auto mode: a shower. In, fan on, still for 25 min: still occupied; then empty after 30; the fan off 10 min later
mock.api("PUT", "/api/mode", { mode = "Auto" })
local function tick(s) mock.jump(s); S._internal.learn_tick() end
local function fan_cmds(id) local n, last = 0, nil; for _, x in ipairs(mock.sent_devices) do if x.id == id then n = n + 1; last = x.cmd end end return n, last end
mock.set_var(304, 1000, "0"); tick(4); mock.set_var(304, 1000, "1")
T.eq(S.L.tracker.occupied.bath, true, "in the bathroom")
mock.set_var(205, 1001, "100")
mock.sent_devices = {}
for _ = 1, 100 do tick(15) end   -- 25 min
T.eq(S.L.tracker.occupied.bath, true, "25 min still, fan running: still occupied")
for _ = 1, 24 do tick(15) end    -- 31 min
T.eq(S.L.tracker.occupied.bath, false, "empty 30 min after the last motion")
for _ = 1, 36 do tick(15) end    -- 9 min on
T.eq((fan_cmds(205)), 0, "the fan runs on")
for _ = 1, 8 do tick(15) end     -- 11 min
local n, cmd = fan_cmds(205)
T.eq(n, 1, "turned off once"); T.eq(cmd, "OFF", "with its off command")
local note
for _, e in ipairs(S.L.shadow.recent) do if e.kind == "fan_off" then note = e end end
T.ok(note and note.room == "bath", "in the Shadow report's recent list")
mock.set_var(205, 1001, "0")

-- turned on in an empty room: run-on from then. Paused: left on
mock.sent_devices = {}
mock.set_var(205, 1001, "100")
mock.api("PUT", "/api/auto/pause", { minutes = 0 })
for _ = 1, 50 do tick(15) end
T.eq((fan_cmds(205)), 0, "paused: left running")
mock.api("PUT", "/api/auto/pause", { resume = true })
tick(15)
T.eq((fan_cmds(205)), 1, "resumed: off at once (its run-on ran out while paused)")
mock.set_var(205, 1001, "0")
for _ = 1, 50 do tick(15) end
T.eq((fan_cmds(205)), 1, "off: nothing more sent")

-- the learning report lists it
local lines = S.report()
local found
for _, l in ipairs(lines) do if l:find('"fan":205', 1, true) then found = l end end
T.ok(found and found:find('"type":"light"', 1, true), "the report lists the fan: " .. tostring(found))

-- kept through a reboot
mock.boot()
T.eq(S.settings.fans[2].type, "relay", "the fans are kept")
_, s = mock.api("GET", "/api/state")
for _, d in ipairs(s.devices) do if d.id == 601 then T.eq(d.kind, "fan", "the relay is a fan after a reboot") end end
return T.n
