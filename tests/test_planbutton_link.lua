-- A floorplan page is matched to its Floorplan button even when registering was lost (the button says what it is
-- with each request), or when its requests reach the main driver directly (the page's VIEW / BTN); a room's
-- automatic control can be toggled from it where the button's Room Control allows
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")
local PL = require("lib.pagelink")

X.project(mock)
local St = require("lib.store")
local FP = require("lib.floorplan")
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
mock.boot()

local n = 0
local function req(params, method, path, body)
  n = n + 1
  local d = { ID = "q" .. n, METHOD = method, PATH = path, BODY = body and J.encode(body) or "", SIZE = "60000" }
  for k, v in pairs(params.page or {}) do d[k] = v end
  local t = { DATA = PL.b64enc(J.encode(d)) }
  for k, v in pairs(params.button or {}) do t[k] = v end
  mock.sent_devices, mock.dataui = {}, {}
  ExecuteCommand("IO_API", t)
  local piece = t.REPLY_TO and PL.b64dec(mock.sent_devices[#mock.sent_devices].params.PIECE64) or PL.b64dec(mock.dataui[#mock.dataui].params.PIECE)
  return J.decode(piece:match("^[^|]*|[^|]*|[^|]*|[^|]*|(.*)$"))
end

-- 1. no registration: the button's own description of itself is enough
local via = { button = { REPLY_TO = "710", KIND = "plan", LIGHTS = "1", ROOMOFF = "0", CONTROL = "1", UNLOCKED = "0" } }
local v = req(via, "GET", "/api/view")
T.eq(v.data.kind, "plan", "known from its requests"); T.eq(v.data.lights, true, "lights allowed"); T.eq(v.data.control, true, "room control allowed")
T.eq(v.data.roomoff, false, "room off not")
T.eq(S.ctl_views[710].kind, "plan", "and now registered")
-- toggling a room's control
local r = req(via, "POST", "/api/room/control", { room = "kit" })
T.eq(r.status, 200, "toggled"); T.eq(r.data.on, false, "kitchen off"); T.eq(S.settings.control.rooms.kit, false, "saved")
r = req(via, "POST", "/api/room/control", { room = "kit" })
T.eq(r.data.on, true, "and back on")
T.eq(req(via, "POST", "/api/room/control", { room = "nowhere" }).status, 404, "an unknown room")
Properties["Touchscreen Control"] = "Not allowed"
T.eq(req(via, "POST", "/api/room/control", { room = "kit" }).status, 403, "Touchscreen Control blocks it")
Properties["Touchscreen Control"] = "Allowed"
local nocontrol = { button = { REPLY_TO = "710", KIND = "plan", LIGHTS = "1", ROOMOFF = "0", CONTROL = "0", UNLOCKED = "0" } }
T.eq(req(nocontrol, "POST", "/api/room/control", { room = "kit" }).status, 403, "Room Control: Not allowed")

-- 2. the page's requests straight to the main driver (no REPLY_TO): matched by the page's ?v=, or the only button
local direct = { page = { VIEW = "plan", BTN = "710" } }
T.eq(req(direct, "GET", "/api/view").data.kind, "plan", "by the button id on its address")
direct = { page = { VIEW = "plan", BTN = "" } }
T.eq(req(direct, "GET", "/api/view").data.kind, "plan", "by the only Floorplan button")
T.eq(req(direct, "POST", "/api/light", { id = 202, on = false }).status, 200, "and can switch a light")
-- two Floorplan buttons and no id: can't tell, so it may only look
S.register_view(711, "", "", { KIND = "plan", LIGHTS = "1", ROOMOFF = "1" })
v = req(direct, "GET", "/api/view")
T.eq(v.data.kind, "view", "two buttons, no id: view only")
T.eq(req(direct, "POST", "/api/light", { id = 202, on = true }).status, 403, "no switching then")
-- this driver's own button page: view only
T.eq(req({ page = { VIEW = "1" } }, "GET", "/api/view").data.kind, "view", "the main button's page looks only")
return T.n
