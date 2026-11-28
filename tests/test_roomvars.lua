-- Room variables follow the rooms: renaming or deleting a room after a restart removes its old variables,
-- and leftovers from earlier versions are cleared at start-up (but never while the floorplan can't be read)
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local St = require("lib.store")
local FP = require("lib.floorplan")

X.project(mock)
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
-- left behind by an earlier version: rooms renamed after a restart
mock.vars["Room 1 Occupied"] = "0"
mock.vars["Room 2 2 Occupied"] = "0"
mock.vars["Old Den Automatic Control"] = "1"
mock.boot()
T.eq(mock.vars["Room 1 Occupied"], nil, "leftover removed at start-up")
T.eq(mock.vars["Room 2 2 Occupied"], nil, "another")
T.eq(mock.vars["Old Den Automatic Control"], nil, "and an Automatic Control one")
T.eq(mock.vars["Kitchen Occupied"], "0", "current rooms kept"); T.eq(mock.vars["Kitchen Automatic Control"], "1", "with their control variable")
T.eq(mock.vars["HOME_OCCUPIED"], "0", "the driver's own variables kept")
T.ok(mock.vars["IO_API_REPLY_1"] ~= nil, "and its hidden ones")

-- a restart, then the kitchen is renamed: the old names go
mock.clock = mock.clock + 60
mock.boot()
local fp = X.plan()
fp.rooms[2].name = "Scullery"
mock.api("PUT", "/api/floorplan", { floorplan = fp, force = true })
T.eq(mock.vars["Kitchen Occupied"], nil, "old Occupied removed after the rename")
T.eq(mock.vars["Kitchen Automatic Control"], nil, "old Automatic Control removed")
T.eq(mock.vars["Scullery Occupied"], "0", "new name added"); T.eq(mock.vars["Scullery Automatic Control"], "1", "both")

-- another restart, then the landing is deleted
mock.clock = mock.clock + 60
mock.boot()
table.remove(fp.rooms, 4)
fp.openings[3] = nil
for i = #fp.devices, 1, -1 do if fp.devices[i].floor == "f2" then table.remove(fp.devices, i) end end
mock.api("PUT", "/api/floorplan", { floorplan = fp, force = true })
T.eq(mock.vars["Landing Occupied"], nil, "deleted room's variable removed after a restart")
T.eq(mock.vars["Landing Automatic Control"], nil, "both")

-- a floorplan that can't be read: nothing is swept (the plan in use is empty)
mock.clock = mock.clock + 60
local events_before, bindings_before = 0, 0
for _ in pairs(mock.dyn) do events_before = events_before + 1 end
for _ in pairs(mock.dyn_bindings) do bindings_before = bindings_before + 1 end
local deleted_before = #mock.dyn_deleted
mock.files["floorplan.json"] = "{broken"
mock.persist["floorplan"] = "{broken"
mock.boot()
T.ok(S.fp_unreadable, "unreadable plan")
T.eq(mock.vars["Scullery Occupied"], "0", "room variables left alone")
T.eq(#mock.dyn_deleted, deleted_before, "no room events deleted (their programming would go with them)")
local events_after, bindings_after = 0, 0
for _ in pairs(mock.dyn) do events_after = events_after + 1 end
for _ in pairs(mock.dyn_bindings) do bindings_after = bindings_after + 1 end
T.eq(events_after, events_before, "room events all still there"); T.ok(events_before > 0, "(there were some)")
T.eq(bindings_after, bindings_before, "keypad connections all still there")
return T.n
