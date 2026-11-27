-- Advanced Lighting scenes: finding the agent and its scenes, listening for them, running them, and learning them
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local SC = require("lib.scenes")
local MD = require("lib.model")
local J = require("lib.json")

X.project(mock)
mock.add_agent(900)
mock.clock = os.time({ year = 2026, month = 11, day = 2, hour = 6, min = 0, sec = 0 })
mock.boot()

-- helpers
T.eq(SC.key(900, 7), "s900_7", "scene key")
local a, i = SC.parse_key("s900_7"); T.eq(a, 900, "agent from key"); T.eq(i, 7, "scene from key")
local id, kind = SC.event_of(35); T.eq(id, 7, "event 35 is scene 7"); T.eq(kind, "activated", "activated")
T.eq(select(2, SC.event_of(36)), "deactivated", "+1 deactivated"); T.eq(select(2, SC.event_of(39)), "invoked", "+4 invoked")
T.eq(select(2, SC.event_of(37)), nil, "+2 (all members 100) ignored")
local l = SC.parse_list('<scenes><scene id="3" name="Kitchen Bright"/><scene><id>5</id><name>Movie &amp; Popcorn</name></scene></scenes>')
T.eq(#l, 2, "two scenes parsed"); T.eq(l[1].name, "Kitchen Bright", "attribute form"); T.eq(l[2].name, "Movie & Popcorn", "element form, unescaped")

-- the agent is found; asking it for its scenes (not documented): nothing, then a reply that lists them
local _, sc = mock.api("GET", "/api/scenes")
T.eq(#sc.agents, 1, "agent found"); T.eq(sc.agents[1].id, 900, "its id")
local _, d = mock.api("POST", "/api/scenes/discover")
T.eq(#d.found, 0, "no scene list from this agent"); T.eq(#d.tried, 3, "three requests tried, shown to the page")
mock.agent_reply = { GET_SCENE_LIST = '<scene id="7" name="Kitchen Bright"/><scene id="8" name="Kitchen Off"/>' }
_, d = mock.api("POST", "/api/scenes/discover")
T.eq(#d.found, 2, "found through GET_SCENE_LIST"); T.eq(d.found[1].name, "Kitchen Bright", "with names")

-- listening: run a scene from a keypad and it shows up with its id
mock.api("POST", "/api/scenes/listen", { on = true })
T.ok(mock.registered["900:" .. (12 * 5)], "listening to scene ids 0..199")
mock.run_scene(900, 12)
local _, sc2 = mock.api("GET", "/api/scenes")
T.eq(#sc2.listening.heard, 1, "heard one scene"); T.eq(sc2.listening.heard[1].id, 12, "scene 12"); T.eq(sc2.listening.heard[1].known, false, "not on the plan yet")
mock.api("POST", "/api/scenes/listen", { on = false })
T.ok(not mock.registered["900:" .. (12 * 5)], "stopped listening")

-- scenes on the plan: the kitchen's scene, and record mode
local plan = X.plan()
plan.scenes = { { agent = 900, id = 7, name = "Kitchen Bright", room = "kit" }, { agent = 900, id = 9, name = "Nowhere" } }
local st, r = mock.api("PUT", "/api/floorplan", { floorplan = plan, base_rev = 0 })
T.eq(st, 200, "saved with scenes"); T.eq(#r.floorplan.scenes, 2, "scenes kept")
T.ok(r.checks.ready, "still ready")
T.has(r.checks.warnings, function(w) return w.text:find("Nowhere isn't in a room", 1, true) end, "a scene with no room is a warning")
T.ok(mock.registered["900:35"] and mock.registered["900:36"] and mock.registered["900:39"], "listening to scene 7's events")
T.ok(not mock.registered["900:60"], "not to scene 12 (not on the plan)")

-- run it from the page: the agent gets ACTIVATE_SCENE { SCENE_ID }
mock.sent_devices = {}
mock.api("POST", "/api/scenes/run", { agent = 900, id = 7, action = "activate" })
T.eq(mock.sent_devices[1].id, 900, "to the agent"); T.eq(mock.sent_devices[1].cmd, "ACTIVATE_SCENE", "activate")
T.eq(mock.sent_devices[1].params.SCENE_ID, 7, "SCENE_ID")
mock.api("POST", "/api/scenes/run", { agent = 900, id = 7, action = "deactivate" })
T.eq(mock.sent_devices[2].cmd, "DEACTIVATE_SCENE", "off")
T.eq((mock.api("POST", "/api/scenes/run", { agent = 900, id = 7, action = "explode" })), 400, "unknown action")

-- live state
mock.run_scene(900, 7)
local _, lv = mock.api("GET", "/api/live")
T.eq(lv.live["s900_7"].on, true, "scene shown active")
mock.scene_off(900, 7)
_, lv = mock.api("GET", "/api/live")
T.eq(lv.live["s900_7"].on, false, "and off")

-- learning: weekday mornings where people run the kitchen scene instead of the downlights
mock.api("PUT", "/api/mode", { mode = "Record" })
local H = X.mornings(mock, 0)
local function morning()
  while os.date("*t", mock.clock).wday == 1 or os.date("*t", mock.clock).wday == 7 do H.next_day() end
  H.at(7, 30); H.motion(303); H.wait(10); H.motion(301); H.wait(10); H.motion(302); H.wait(2)
  mock.run_scene(900, 7)                                   -- a person at the keypad
  mock.set_var(202, 1001, "80"); mock.advance(3)           -- what the scene does to the downlights
  for _ = 1, 4 do H.wait(150); H.motion(302) end
  mock.scene_off(900, 7); mock.set_var(202, 1001, "0"); mock.advance(3)
  H.wait(1500); H.next_day()
end
for _ = 1, 12 do morning() end
local links = MD.links(S.L.model, "wd:morning", "kit")
local scene, light
for _, x in ipairs(links) do if x.light == "s900_7" then scene = x elseif x.light == 202 then light = x end end
T.ok(scene and scene.linked, "the scene is linked to the kitchen on weekday mornings")
T.ok(not light or light.p == 0, "the downlights the scene turned on aren't counted as a person's")
local evs = require("lib.evlog").read(require("lib.evlog").files()[1])
local sc_ev, dl_ev
for _, e in ipairs(evs) do if e.sc then sc_ev = e end; if e.l == 202 and e.v == 80 then dl_ev = e end end
T.eq(sc_ev.w, "person", "the scene run is logged, by a person"); T.eq(dl_ev.w, "scene", "its light change, as the scene's")

-- the driver's own run is tagged as the driver's
mock.api("POST", "/api/scenes/run", { agent = 900, id = 7, action = "activate" }); mock.run_scene(900, 7)
local last = S.L.log.recent[#S.L.log.recent]
T.eq(last.sc, "s900_7", "logged"); T.eq(last.w, "driver", "run by this driver")

-- Shadow mode would run the scene
mock.scene_off(900, 7)   -- (left on by the driver's run above: Shadow wouldn't run a scene that is on already)
mock.api("PUT", "/api/mode", { mode = "Shadow" })
morning()
local said
for _, e in ipairs(S.L.shadow.recent) do if e.kind == "on" and e.room == "kit" then said = e end end
T.ok(said and said.lights[1].light == "s900_7", "Shadow: into the kitchen, would run Kitchen Bright")
local _, ins = mock.api("GET", "/api/insights")
local found = false
for _, e in ipairs(ins.shadow.recent) do for _, x in ipairs(e.lights) do if x.name == "Kitchen Bright" then found = true end end end
T.ok(found, "named in the report")

-- a restart listens to the plan's scenes again
mock.boot()
T.ok(mock.registered["900:36"], "registered again after a restart")
return T.n
