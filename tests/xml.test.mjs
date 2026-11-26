// driver.xml and driver.lua agree: the same events in the same order (programming refers to events by id, so
// they may only ever be added at the end), and every command and conditional in driver.xml is handled.
import fs from "fs";
import { createRequire } from "module";
const require = createRequire(import.meta.url);
const { mainDriver } = require("../build/driverxml.js");
const lua = fs.readFileSync(new URL("../drivers/main/driver.lua", import.meta.url), "utf8");
let n = 0;
const ok = (c, msg) => { n++; if (!c) { console.error("FAIL xml: " + msg); process.exit(1); } };
const xml = mainDriver({ version: 1, versionLabel: "0", date: "", copyright: "", creator: "" });
const xmlEvents = [...xml.matchAll(/<event><id>(\d+)<\/id><name>([^<]+)<\/name>/g)].map(m => [Number(m[1]), m[2]]);
const luaList = lua.match(/local EVENTS = \{([^}]*)\}/)[1];
const luaEvents = [...luaList.matchAll(/"([^"]+)"/g)].map(m => m[1]);
ok(xmlEvents.length === luaEvents.length, `${xmlEvents.length} events in driver.xml, ${luaEvents.length} in driver.lua`);
xmlEvents.forEach(([id, name], i) => { ok(id === i + 1 && name === luaEvents[i], `event ${id}: ${name} vs ${luaEvents[i]}`); });
// the ids used so far: these names must keep these ids
const PUBLISHED = ["Mode Changed", "Automation Paused", "Automation Resumed", "Home Occupied", "Home Vacant", "Learning Ready", "Override Detected", "New Device Found", "Device Ready"];
PUBLISHED.forEach((name, i) => ok(luaEvents[i] === name, `event ${i + 1} must stay "${name}"`));
for (const m of xml.matchAll(/<command><name>([A-Z_]+)<\/name>/g)) ok(lua.includes(`"${m[1]}"`), `command ${m[1]} handled in driver.lua`);
for (const m of xml.matchAll(/<conditional><id>\d+<\/id><name>([A-Z_]+)<\/name>/g)) ok(lua.includes(`"${m[1]}"`), `conditional ${m[1]} handled`);
for (const m of xml.matchAll(/<action><name>[^<]+<\/name><command>([A-Z_]+)<\/command>/g)) ok(lua.includes(`ACTIONS.${m[1]}`), `action ${m[1]} handled`);
ok(!/[^\x00-\x7f]/.test(xml), "driver.xml is ASCII");
ok(!xml.startsWith("<?xml"), "no xml declaration");
console.log(`ok   xml.test.mjs (${n} checks)`);
