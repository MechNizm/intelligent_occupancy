-- Door devices: another driver (a door or garage Experience button) watched through a variable it shares
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")

X.project(mock)
mock.devices[501] = { c4i = "door_autolock.c4z", name = "Front Door", room = "Hall",
  vars = { [1] = { name = "LAST_MENU_SELECTED", value = "" }, [1001] = { name = "DOOR_STATE", value = "Closed" }, [1002] = { name = "LOCK_STATE", value = "Locked" } } }
mock.devices[502] = { c4i = "garage_roller.c4z", name = "Garage Roller", room = "Garage", vars = { [1000] = { name = "STATE", value = "Down" } } }
mock.boot()

-- the project's other devices, for choosing one
local st, r = mock.api("GET", "/api/project/devices")
T.eq(st, 200, "listed")
local names = {}
for _, d in ipairs(r.devices) do names[d.name] = d end
T.ok(names["Front Door"] ~= nil, "front door listed"); T.eq(names["Front Door"].driver, "door_autolock.c4z", "with its driver file")
T.ok(names["Hall Pendant"] == nil, "lights already known aren't listed")
local _, v = mock.api("GET", "/api/project/vars?id=501")
T.eq(#v.vars, 3, "its variables"); T.eq(v.vars[2].name, "DOOR_STATE", "by id order"); T.eq(v.vars[2].value, "Closed", "with values")

-- chosen: it becomes a contact
st = mock.api("PUT", "/api/doors", { doors = { { id = 501, var = "DOOR_STATE", name = "Front Door" }, { id = 502, var = "1000" } } })
T.eq(st, 200, "saved")
local _, s = mock.api("GET", "/api/state")
local front
for _, d in ipairs(s.devices) do if d.id == 501 then front = d end end
T.ok(front ~= nil, "front door is a device now"); T.eq(front.kind, "contact", "as a contact"); T.eq(front.door, true, "a door device"); T.eq(front.vars.state, 1001, "DOOR_STATE watched")
local _, lv = mock.api("GET", "/api/live")
T.eq(lv.live["501"].open, false, "closed"); T.eq(lv.live["502"].open, false, "garage down = closed")

-- it opens
mock.set_var(501, 1001, "Open")
_, lv = mock.api("GET", "/api/live")
T.eq(lv.live["501"].open, true, "opened")
mock.set_var(502, 1000, "Up")
_, lv = mock.api("GET", "/api/live")
T.eq(lv.live["502"].open, true, "garage up = open")

-- kept through a reboot
mock.clock = mock.clock + 60
mock.boot()
_, lv = mock.api("GET", "/api/live")
T.eq(lv.live["501"].open, true, "still watched after a reboot")
T.eq(S.settings.doors[1].var, "DOOR_STATE", "the choice is kept")

-- removed
mock.api("PUT", "/api/doors", { doors = { { id = 502, var = "1000" } } })
_, s = mock.api("GET", "/api/state")
front = nil
for _, d in ipairs(s.devices) do if d.id == 501 then front = d end end
T.ok(front == nil, "front door removed")
T.ok(mock.listening["501:1001"] == nil, "and no longer watched")
return T.n
