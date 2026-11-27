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
return T.n
