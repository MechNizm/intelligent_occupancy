-- Room times set by hand (0.6.11): how long a still room counts as occupied, and its dwell time, for one time of day
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")

X.project(mock)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })   -- a Monday
mock.boot()
local fp = X.plan()
for _, r in ipairs(fp.rooms) do if r.id == "land" then r.dwell = 20 end end   -- 20 min from its Setup panel
mock.api("PUT", "/api/floorplan", { floorplan = fp, base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
local H = X.mornings(mock, 0)

local function timers(room, band)
  local _, i = mock.api("GET", "/api/insights")
  for _, r in ipairs(i.rooms) do if r.id == room then return r.timers[band], r end end
end
-- motion on the landing, then how long until it counts as empty (s, to the nearest 30 s)
local function empty_after()
  H.at(7, 30); H.motion(303)
  local t0 = mock.clock
  for _ = 1, 200 do
    H.wait(30)
    if mock.vars["Landing Occupied"] == "0" then return mock.clock - t0 end
  end
end

local t, r = timers("land", "wd:morning")
T.eq(t.set, nil, "nothing set"); T.eq(t.dwell_set, nil, "no dwell set"); T.eq(t.dwell, 20, "dwell from the Setup panel"); T.eq(r.dwell, 20, "the room's own")
local s = empty_after()
T.ok(s > 20 * 60 and s <= 21 * 60, "the Setup panel's 20 min dwell keeps it occupied: " .. tostring(s))
H.next_day()

-- no dwell on weekday mornings, and empty after 3 minutes still
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "dwell", minutes = 0 })), 200, "dwell set to none")
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "empty", minutes = 3 })), 200, "empty after set")
t = timers("land", "wd:morning")
T.eq(t.set, 3, "the set time shows"); T.eq(t.dwell_set, 0, "the set dwell shows"); T.eq(t.dwell, 0, "no dwell now")
T.eq(timers("land", "we:morning").set, nil, "weekends: not set"); T.eq(timers("land", "we:morning").dwell, 20, "weekends keep the Setup dwell")
s = empty_after()
T.ok(s > 3 * 60 and s <= 4 * 60, "empty after the 3 minutes set: " .. tostring(s))
H.next_day()

-- a dwell set for this time of day
mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "dwell", minutes = 10 })
s = empty_after()
T.ok(s > 10 * 60 and s <= 11 * 60, "the 10 minute dwell set wins over the shorter time: " .. tostring(s))
H.next_day()

-- kept over a restart
mock.boot()
t = timers("land", "wd:morning")
T.eq(t.set, 3, "set time kept"); T.eq(t.dwell_set, 10, "set dwell kept")

-- back to learned and the Setup panel's
mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "empty" })
mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "dwell", })
t = timers("land", "wd:morning")
T.eq(t.set, nil, "back to learned"); T.eq(t.dwell_set, nil, "back to the Setup dwell"); T.eq(t.dwell, 20, "20 min again")

-- what it refuses
T.eq((mock.api("PUT", "/api/room-times", { room = "nowhere", band = "wd:morning", what = "empty", minutes = 5 })), 400, "an unknown room")
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:never", what = "empty", minutes = 5 })), 400, "an unknown time of day")
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "other", minutes = 5 })), 400, "an unknown time")
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "empty", minutes = 0 })), 400, "empty after at least a minute")
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "dwell", minutes = 241 })), 400, "nor over 4 hours")


-- all times of day at once (0.6.12)
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "empty", minutes = 7, all = true })), 200, "empty after, every time of day")
T.eq((mock.api("PUT", "/api/room-times", { room = "land", band = "wd:morning", what = "dwell", minutes = 0, all = true })), 200, "no dwell, every time of day")
local _, ins = mock.api("GET", "/api/insights")
for _, b in ipairs(ins.bands) do
  local x = timers("land", b.key)
  T.eq(x.set, 7, "7 min at " .. b.key); T.eq(x.dwell_set, 0, "no dwell at " .. b.key)
end
T.eq(timers("hall", "wd:morning").set, nil, "other rooms untouched")
mock.api("PUT", "/api/room-times", { room = "land", band = "we:late", what = "empty", all = true })
for _, b in ipairs(ins.bands) do T.eq(timers("land", b.key).set, nil, "back to learned at " .. b.key) end
T.eq(timers("land", "wd:morning").dwell_set, 0, "the dwell kept")

return T.n
