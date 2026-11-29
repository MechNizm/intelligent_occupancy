-- Sitting still: a room's dwell time, and a room that stays occupied until they're seen walking out (a studio
-- whose only way out is the hall). In the test home the landing is that room: the stairs to the hall are its only way.
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local TR = require("lib.tracker")
local FP = require("lib.floorplan")
local J = require("lib.json")

local function plan(edit)
  local p = X.plan()
  for _, r in ipairs(p.rooms) do if r.id == "land" then edit(r) end end
  return p
end
local function tracker(fp, sink) return TR.new(fp, sink or {}, function() return 120 end, {}, function() return nil end) end
local function motion(tr, t, s) TR.motion(tr, t, s, true); TR.motion(tr, t + 4, s, false) end

-- before: in from the hall, then sitting still; empty two minutes later
local tr = tracker(X.plan())
motion(tr, 0, 301); motion(tr, 10, 303)
TR.tick(tr, 200)
T.eq(tr.occupied.land, false, "without the option: empty after its 2 minute timer, though they're sitting there")

-- until they leave
local fp = plan(function(r) r.until_exit = true; r.exit_max = 240 end)
local vac = {}
tr = tracker(fp, { occupied = function(r, on, t) if not on then vac[r] = t end end })
motion(tr, 0, 301); motion(tr, 10, 303)
motion(tr, 15, 301)            -- the hall sees them again just after they went in: still going in
TR.tick(tr, 200); T.eq(tr.occupied.land, true, "sitting still: still occupied after 2 minutes")
motion(tr, 600, 301)           -- someone else in the hall, while the landing has been still for 10 minutes
TR.tick(tr, 2000); T.eq(tr.occupied.land, true, "motion in the hall while it's still is someone else")
T.eq(tr.visit.land.exited, nil, "not counted as them leaving")
motion(tr, 3000, 303)          -- they get up
motion(tr, 3008, 301)          -- and walk out into the hall
T.eq(tr.visit.land.exited, 3008, "seen walking out")
motion(tr, 3012, 303)          -- (the landing sensor sees them in the doorway on the way out)
T.eq(tr.visit.land.exited, 3008, "motion just after isn't them back in")
TR.tick(tr, 3100); T.eq(tr.occupied.land, true, "empties on its timer after they walked out, not at once")
TR.tick(tr, 3140); T.eq(tr.occupied.land, false, "empty 2 minutes after its last motion")

-- back in after walking out: waiting for them to leave again
tr = tracker(fp)
motion(tr, 0, 301); motion(tr, 10, 303); motion(tr, 100, 303); motion(tr, 105, 301)
T.ok(tr.visit.land.exited ~= nil, "walked out")
motion(tr, 130, 303)
T.eq(tr.visit.land.exited, nil, "back in: waiting for them to leave again")
TR.tick(tr, 1000); T.eq(tr.occupied.land, true, "and stays occupied")

-- never seen leaving: empty after the longest it waits
tr = tracker(fp)
motion(tr, 0, 301); motion(tr, 10, 303)
TR.tick(tr, 14 + 240 * 60 - 1); T.eq(tr.occupied.land, true, "waits up to 4 hours")
TR.tick(tr, 14 + 240 * 60 + 1); T.eq(tr.occupied.land, false, "then empty")

-- a door opening on the way out counts as walking out
local fpd = plan(function(r) r.until_exit = true end)
fpd.devices[#fpd.devices + 1] = { id = 401, kind = "contact", floor = "f1", x = 1, y = 7, opening = "o3" }
tr = tracker(fpd)
motion(tr, 0, 301); motion(tr, 10, 303)
TR.contact(tr, 900, 401, true)
T.eq(tr.visit.land.exited, 900, "the door opened")
T.eq(tr.until_exit.land, 240 * 60, "4 hours by default")

-- a dwell time: at least 10 minutes, whatever was learned
tr = tracker(plan(function(r) r.dwell = 10 end))
motion(tr, 0, 301); motion(tr, 10, 303)
TR.tick(tr, 600); T.eq(tr.occupied.land, true, "occupied within its dwell")
TR.tick(tr, 615); T.eq(tr.occupied.land, false, "empty 10 minutes after its last motion")
-- with until they leave: the dwell after they walked out
tr = tracker(plan(function(r) r.dwell = 10; r.until_exit = true end))
motion(tr, 0, 301); motion(tr, 10, 303); motion(tr, 100, 303); motion(tr, 106, 301)
TR.tick(tr, 650); T.eq(tr.occupied.land, true, "walked out: its dwell still applies")
TR.tick(tr, 705); T.eq(tr.occupied.land, false, "then empty")

-- a room with no sensor of its own is watched through its neighbour instead: the option doesn't apply
local fpn = plan(function(r) r.until_exit = true end)
table.remove(fpn.devices, 7)
T.eq(tracker(fpn).until_exit.land, nil, "no sensor: not used")

-- kept in the floorplan, within limits
local clean = FP.clean(plan(function(r) r.until_exit = true; r.exit_max = 90.4; r.dwell = 5 end))
local land
for _, r in ipairs(clean.rooms) do if r.id == "land" then land = r end end
T.eq(land.until_exit, true, "until they leave"); T.eq(land.exit_max, 90, "for at most 90 minutes"); T.eq(land.dwell, 5, "dwell 5 minutes")
clean = FP.clean(plan(function(r) r.exit_max = 9999; r.dwell = 999 end))
for _, r in ipairs(clean.rooms) do if r.id == "land" then land = r end end
T.eq(land.until_exit, false, "off by default"); T.eq(land.exit_max, 240, "out of range: 4 hours"); T.eq(land.dwell, J.null, "out of range: none")

-- through the driver: the Insights tab says it's waiting for them to leave
X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 9, min = 0, sec = 0 })
mock.boot()
mock.api("PUT", "/api/floorplan", { floorplan = plan(function(r) r.until_exit = true; r.dwell = 3 end), base_rev = 0 })
T.eq(mock.api("PUT", "/api/mode", { mode = "Record" }), 200, "recording")
mock.set_var(301, 1000, "0"); mock.jump(4); mock.set_var(301, 1000, "1"); mock.jump(6)
mock.set_var(303, 1000, "0"); mock.jump(4); mock.set_var(303, 1000, "1")
mock.jump(1800); S._internal.learn_tick()
T.eq(mock.vars["Landing Occupied"], "1", "still occupied after half an hour sitting still")
local _, ins = mock.api("GET", "/api/insights")
local r
for _, x in ipairs(ins.rooms) do if x.id == "land" then r = x end end
T.eq(r.until_exit, 240, "until they leave, up to 240 minutes"); T.eq(r.waiting, true, "waiting for them to leave"); T.eq(r.dwell, 3, "dwell shown")

return T.n
