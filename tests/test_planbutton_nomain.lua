-- The Floorplan button with no Main Driver chosen: the page is told so at once (not left to time out), and the
-- Page Requests property says what happened
local T = require("t")
local mock = require("c4mock")
local J = require("lib.json")
local PL = require("lib.pagelink")

local root = package.path:match("^([^;]*)drivers/main/%?%.lua") or ""
C4.GetDeviceID = function() return 710 end
dofile(root .. "drivers/control/driver.lua")
VIEW_KIND = "plan"
Properties["Main Driver"] = ""
OnDriverLateInit()
T.eq(Properties["Status"], "Choose the Intelligent Occupancy driver in Main Driver", "status says what's missing")
mock.dataui = {}
local data = PL.b64enc(J.encode({ ID = "123", METHOD = "GET", PATH = "/api/state", SIZE = "4000" }))
ExecuteCommand("IO_API", { DATA = data })
local piece = PL.b64dec(mock.dataui[1].params.PIECE)
T.ok(piece:match("^123|0|"), "the page gets an answer for its request")
local r = J.decode(piece:match("^[^|]*|[^|]*|[^|]*|[^|]*|(.*)$"))
T.eq(r.status, 503, "an error"); T.ok(r.data.error:find("Main Driver", 1, true), "naming Main Driver")
T.ok(Properties["Page Requests"]:find("Main Driver isn't set", 1, true), "Page Requests says so")
return T.n
