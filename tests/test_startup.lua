-- Start-up: the first reading of each light and sensor is where it is, not a change, so nothing is logged for it
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")

X.project(mock)
mock.boot()
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
mock.api("PUT", "/api/mode", { mode = "Record" })
mock.advance(5)
local function lights_logged()
  local n = 0
  for _, e in ipairs(S.L.log.recent) do if e.l then n = n + 1 end end
  return n
end
T.eq(lights_logged(), 0, "nothing logged on starting to record")

-- a reload in Record mode, with one light on: its level is read, not logged
mock.set_var(201, 1001, "80", true)
mock.clock = mock.clock + 60
mock.boot()
mock.advance(5)
T.eq(lights_logged(), 0, "nothing logged after a reload")
local _, live = mock.api("GET", "/api/live")
T.eq(live.live["201"].level, 80, "its level is known")

-- a real change after that is logged, with where it was before
mock.set_var(201, 1001, "0"); mock.advance(3)
local e = S.L.log.recent[#S.L.log.recent]
T.eq(e.l, 201, "the change is logged"); T.eq(e.p, 80, "from 80%"); T.eq(e.v, 0, "to 0%")
-- a light marked "Switched by programming": logged as programming, not learned, kept out of the room's lights
local plan = X.plan()
for _, d in ipairs(plan.devices) do if d.id == 201 then d.programmed = true end end
local _, cur = mock.api("GET", "/api/state")
local st = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = cur.floorplan.rev })
T.eq(st, 200, "plan saved")
local _, now = mock.api("GET", "/api/state")
local saved
for _, d in ipairs(now.floorplan.devices) do if d.id == 201 then saved = d end end
T.eq(saved and saved.programmed, true, "kept with the floorplan")
mock.set_var(301, 1000, "0"); mock.advance(2)
mock.set_var(201, 1001, "100"); mock.advance(3)
e = S.L.log.recent[#S.L.log.recent]
T.eq(e.l, 201, "logged"); T.eq(e.w, "programmed", "as programming")
local v = S.L.tracker.visit["hall"]
T.ok(v and v.on[201] == nil, "not learned as wanted in the hall")
for _, l in ipairs(v.lights) do T.ok(l ~= 201, "not one of the hall's lights to turn off") end

-- an update or reboot: the event log's latest events and today's count come back from the file
local before_n, before_last = S.L.log.today_n, S.L.log.recent[#S.L.log.recent]
local model_n = S.L.model.n
T.ok(before_n >= 3, "events today before the restart")
OnDriverDestroyed()
mock.clock = mock.clock + 30
mock.boot()
T.eq(S.L.log.today_n, before_n, "today's count kept")
local after_last = S.L.log.recent[#S.L.log.recent]
T.eq(after_last and after_last.t, before_last.t, "latest event back"); T.eq(after_last.l, before_last.l, "the same one")
local _, ins = mock.api("GET", "/api/insights")
T.ok(#ins.recent >= before_n, "the Insights page lists them again")
T.eq(ins.log.today, before_n, "and counts them")
T.eq(S.L.model.n, model_n, "what it learned is kept")

return T.n
