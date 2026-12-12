// Runs the real driver.lua (through fengari, against tests/c4mock.lua and a sample project) behind the Setup page,
// for checking the page in a browser:  node tests/sim_server.js [port]   then open http://localhost:8765/
//   ?view=1   the read-only Navigator view; /insights.html the Insights tab; /control.html the companion button's page
//   LEARN=1   starts in Record mode with three weeks of weekday mornings learned (SHADOW=1: then two weeks in Shadow mode)
//   /?view=plan the Floorplan button's page (lights and room AV by touch, through a simulated button 710)
//   /feedback.html the Feedback tab (?view=feedback: as the Feedback button's page); FEEDBACK=1 starts in Auto mode
//   with a sample list of its actions to score
//   /sim/av?id=601&video=61 turns a room's TV on (&audio=70 plays music; neither turns it off)
//   FAIL_RATE=0.2 node tests/sim_server.js   makes a fifth of requests fail, to check the page's retries
//   FANS=1   adds a bathroom off the hall with an extract fan on a light driver (205, running), a 30 min fan dwell
//   and a 10 min run-on, and a fan relay (611) not chosen yet
// People "walk" through the sample home every few seconds, so sensors and lights change.
const http = require("http");
const fs = require("fs");
const path = require("path");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require("fengari");

const root = path.resolve(__dirname, "..").replace(/\\/g, "/");
const port = Number(process.argv[2]) || 8765;
const FAIL = Number(process.env.FAIL_RATE || 0);
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
function run(code) {
  if (lauxlib.luaL_dostring(L, to_luastring(code)) !== 0) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
  const v = lua.lua_type(L, -1) === lua.LUA_TSTRING ? to_jsstring(lua.lua_tostring(L, -1)) : null;
  lua.lua_settop(L, 0);
  return v;
}
run(`package.path = "${root}/drivers/main/?.lua;${root}/tests/?.lua;" .. package.path
  mock = require("c4mock")
  X = require("fixtures")
  X.project(mock)
  mock.add_agent(900)   -- an Advanced Lighting agent (its scenes are run with /sim/scene?id=7)
  mock.devices[501] = { c4i = "door_autolock.c4z", name = "Front Door", room = "Hall",
    vars = { [1] = { name = "LAST_MENU_SELECTED", value = "" }, [1001] = { name = "DOOR_STATE", value = "Closed" }, [1002] = { name = "LOCK_STATE", value = "Locked" } } }
  mock.devices[502] = { c4i = "garage_roller.c4z", name = "Garage Roller", room = "Garage", vars = { [1000] = { name = "STATE", value = "Down" } } }
  ${process.env.FANS ? `mock.add_light(205, "Bathroom Fan", "Bathroom", 100)
  mock.add_sensor(304, "Bathroom Motion", "Bathroom", "1")
  mock.devices[611] = { c4i = "relaysingle_relay_c4.c4i", name = "Ensuite Fan Relay", room = "Ensuite", vars = { [1000] = { name = "STATE", value = "0" } } }` : ""}
  mock.add_contact(401, "Kitchen Door", "Kitchen", "1")   -- a door reed (opened with /sim/contact?id=401&open=1)
  -- Control4 rooms with audio and video (/sim/av?id=601&video=61 or &audio=70; neither = off)
  mock.add_room(601, "Living Room", { video = 81, audio = { 82 } })
  mock.add_room(602, "Kitchen", { audio = { 83 } })
  mock.add_room(603, "Landing", { video = 84 })
  mock.clock = os.time()
  ${process.env.EMPTY ? "" : `
  -- start from the sample plan, as if it had been saved before
  local St = require("lib.store")
  local FP = require("lib.floorplan")
  local plan = X.plan()
  ${process.env.FANS ? `table.insert(plan.rooms, { id = "bath", floor = "f1", name = "Bathroom", type = "bathroom", color = "#3d9c9c",
    points = { { 0, 8 }, { 3, 8 }, { 3, 11 }, { 0, 11 } }, fan_dwell = 30, fan_runon = 10 })
  table.insert(plan.openings, { id = "o4", type = "door", floor = "f1", x = 1.5, y = 8, rooms = { "hall", "bath" } })
  table.insert(plan.devices, { id = 304, kind = "sensor", floor = "f1", x = 1.5, y = 9.5, radius = 2, covers = { "bath" } })
  table.insert(plan.devices, { id = 205, kind = "fan", floor = "f1", x = 0.8, y = 10.2, room = "bath" })
  St.save("settings", { fans = { { id = 205, var = "LIGHT_LEVEL", type = "light", off = "OFF", name = "Bathroom Fan" } } }, mock.clock - 3600)` : ""}
  St.save("floorplan", FP.clean(plan), mock.clock - 3600)`}
  mock.boot()
  ${process.env.LEARN ? `
  -- three weeks of mornings in Record mode, ending now
  mock.clock = os.time() - ${process.env.SHADOW ? 37 : 23} * 86400
  mock.api("PUT", "/api/mode", { mode = "Record" })
  X.mornings(mock, 15)
  ${process.env.SHADOW ? 'mock.api("PUT", "/api/mode", { mode = "Shadow" })\n  X.mornings(mock, 10)' : ""}
  mock.clock = os.time()` : ""}
  ${process.env.FEEDBACK ? `
  -- Auto mode, with a sample of what it did this evening (some scored, some with the driver's own guess)
  S.settings.mode = "Auto"
  local FB = require("lib.feedback")
  local t0 = os.time() - 3 * 3600
  local function add(dt, kind, room, from, why, lights, levels)
    return FB.add(S.fb, { t = t0 + dt, kind = kind, room = room, from = from, why = why, lights = lights }, { levels = levels, band = "Weekday evening" }, t0 + dt)
  end
  add(0, "auto_on", "hall", nil, nil, { 201 }, { [201] = 80 })
  local k = add(20, "ahead", "kit", "hall", nil, { 202 }, { [202] = 40 })
  FB.score(S.fb, k.id, "good", nil, "touchscreen", t0 + 400)
  add(900, "ahead", "liv", "kit", nil, { 203 }, { [203] = 30 })
  add(940, "ahead_off", "liv", nil, "wrong", { 203 }, nil)
  add(1800, "warn", "kit", nil, nil, { 202 }, { [202] = 100 })
  add(1812, "came_back", "kit", nil, nil, {}, nil)
  local o = add(4000, "auto_off", "land", nil, nil, { 204 }, nil)
  FB.score(S.fb, o.id, "too_early", "Was reading on the landing", "composer", t0 + 4100)
  local o2 = add(6000, "auto_off", "land", nil, nil, { 204 }, nil)
  FB.score(S.fb, o2.id, "too_early", nil, "touchscreen", t0 + 6100)
  add(9000, "auto_on", "land", nil, nil, { 204 }, { [204] = 40 })
  add(9100, "hold", "land", nil, "changed", {}, nil)
  add(10200, "ahead", "kit", "hall", nil, { 202 }, { [202] = 40 })` : ""}
  require("lib.c4io").now = function() return os.time() end
  ${process.env.FEEDBACK ? 'ExecuteCommand("IO_REGISTER_VIEW", { DEVICE_ID = "720", KIND = "feedback" })' : ""}
  -- a Floorplan button (device 710) that may switch lights and turn rooms off; the simulated lights and rooms obey
  ExecuteCommand("IO_REGISTER_VIEW", { DEVICE_ID = "710", KIND = "plan", LIGHTS = "1", ROOMOFF = "1", CONTROL = "1", UNLOCKED = "0" })
  local send = C4.SendToDevice
  function C4:SendToDevice(id, cmd, params)
    send(self, id, cmd, params)
    local d = mock.devices[tonumber(id)]
    if d and d.c4i == "light_v2.c4i" and (cmd == "ON" or cmd == "OFF") then mock.set_var(tonumber(id), 1001, cmd == "ON" and 80 or 0) end
    if d and d.c4i == "roomdevice.c4i" and cmd == "ROOM_OFF" then mock.room_av(tonumber(id), {}) end
  end`);

const page = name => fs.readFileSync(path.join(root, `dist/pages/${name}.html`), "utf8");
// the page talks to the driver through window.IOBridge (bridge.js, transport 1): POST /sim/api here
// (?view=plan: as the Floorplan button's touchscreen page, through button 710)
const shim = `<script>window.IOBridge=async function(m,p,b){const r=await fetch(/view=(plan|feedback)/.test(location.search)?"/sim/nav":"/sim/api",{method:"POST",body:JSON.stringify({m:m,p:p,b:b||""})});if(!r.ok)throw new Error("sim "+r.status);return r.text();};</script>`;

http.createServer((req, res) => {
  if (req.url === "/" || req.url.startsWith("/?") || req.url.startsWith("/setup.html") || req.url.startsWith("/insights.html") || req.url.startsWith("/control.html") || req.url.startsWith("/feedback.html")) {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    const name = req.url.startsWith("/insights.html") ? "insights" : req.url.startsWith("/control.html") ? "control" : req.url.startsWith("/feedback.html") ? "feedback" : "setup";
    res.end(page(name).replace("<head>", "<head>" + shim));
    return;
  }
  if (req.url.startsWith("/sim/scene")) {   // a keypad running a scene: /sim/scene?id=7 (&off=1)
    const q = new URL(req.url, "http://x").searchParams;
    run(`mock.${q.get("off") ? "scene_off" : "run_scene"}(900, ${Number(q.get("id")) || 0})`);
    res.writeHead(200); res.end("ok"); return;
  }
  if (req.url.startsWith("/sim/av")) {
    const q = new URL(req.url, "http://x").searchParams;
    run(`mock.room_av(${Number(q.get("id")) || 0}, { video = ${Number(q.get("video")) || 0}, audio = ${Number(q.get("audio")) || 0} })`);
    res.writeHead(200); res.end("ok"); return;
  }
  if (req.url.startsWith("/sim/contact")) {
    const q = new URL(req.url, "http://x").searchParams;
    run(`mock.set_var(${Number(q.get("id")) || 0}, 1000, "${q.get("open") === "1" ? "0" : "1"}")`);
    res.writeHead(200); res.end("ok"); return;
  }
  if ((req.url === "/sim/api" || req.url === "/sim/nav") && req.method === "POST") {
    let body = "";
    req.on("data", c => body += c);
    req.on("end", () => {
      if (FAIL && Math.random() < FAIL) { res.writeHead(503); res.end("injected failure"); return; }
      const q = JSON.parse(body);
      lua.lua_pushstring(L, to_luastring(q.b)); lua.lua_setglobal(L, to_luastring("SIM_BODY"));
      const out = req.url === "/sim/nav"
        ? run(`S.nav_from = ${/feedback/.test(req.headers.referer || "") ? 720 : 710}; local r = S.nav_request(${JSON.stringify(q.m)}, ${JSON.stringify(q.p)}, SIM_BODY); S.nav_from = nil; return r`)
        : run(`return UIRequest("IO_API", { METHOD = ${JSON.stringify(q.m)}, PATH = ${JSON.stringify(q.p)}, BODY = SIM_BODY })`);
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(out);
    });
    return;
  }
  res.writeHead(404); res.end("not found");
}).listen(port, () => console.log(`Setup page with the simulated driver: http://localhost:${port}/`));

// someone walks hall -> kitchen -> living room -> hall -> landing, turning lights on and off
const steps = [
  ["s", 301, 1], ["l", 201, 80], ["s", 301, 0], ["s", 302, 1], ["l", 202, 100], ["s", 302, 0],
  ["l", 203, 100], ["l", 202, 0], ["s", 301, 1], ["l", 203, 0], ["s", 303, 1], ["l", 204, 40], ["s", 301, 0], ["s", 303, 0], ["l", 201, 0], ["l", 204, 0],
];
let i = 0;
if (!process.env.STILL) setInterval(() => {
  const [k, id, v] = steps[i++ % steps.length];
  run(`mock.set_var(${id}, ${k === "s" ? 1000 : 1001}, "${k === "s" ? (v ? 0 : 1) : v}")`);   // a sensor's STATE: 0 = motion
}, 2500);
