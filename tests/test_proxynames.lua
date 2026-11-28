-- Sensors whose proxy is contactsingle_motionsensor.c4i (no _c4), such as NYCE's Zigbee motion sensor
-- (MotionSensor_zb_nyce_3043.c4i), and contactsingle_contactswitch.c4i contacts, are found too
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")

X.project(mock)
mock.add_sensor(310, "Garage Motion", "Garage", "1")
mock.devices[310].c4i = "contactsingle_motionsensor.c4i"
mock.add_contact(410, "Side Door", "Garage", "1")
mock.devices[410].c4i = "contactsingle_contactswitch.c4i"

for _, older in ipairs({ false, true }) do
  mock.no_get_devices = older   -- also through GetDevicesByC4iName on older systems
  mock.files["settings.json"] = nil
  mock.boot()
  local _, s = mock.api("GET", "/api/state")
  local by = {}
  for _, d in ipairs(s.devices) do by[d.id] = d end
  local how = older and " (GetDevicesByC4iName)" or ""
  T.ok(by[310] ~= nil, "garage motion sensor found" .. how); T.eq(by[310].kind, "sensor", "as a motion sensor" .. how)
  T.eq(by[310].name, "Garage Motion", "with its name" .. how)
  T.ok(by[410] ~= nil and by[410].kind == "contact", "contact switch found" .. how)
  T.ok(by[301] ~= nil, "the usual sensors still found" .. how)
  T.ok(mock.listening["310:1000"], "and watched" .. how)
  mock.set_var(310, 1000, "0")
  local _, lv = mock.api("GET", "/api/live")
  T.eq(lv.live["310"].motion, true, "its motion is seen" .. how)
  mock.set_var(310, 1000, "1")
end
mock.no_get_devices = nil
return T.n
