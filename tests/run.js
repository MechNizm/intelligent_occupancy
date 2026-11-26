// Runs the Lua unit tests with fengari (Lua 5.3 in JavaScript).
// The driver code avoids 5.2+/5.3-only features so the same files run on Control4 (Lua 5.1).
const fs = require("fs");
const path = require("path");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require("fengari");

const root = path.resolve(__dirname, "..").replace(/\\/g, "/");   // forward slashes: root goes into Lua strings
const files = fs.readdirSync(__dirname).filter(f => /^test_.*\.lua$/.test(f)).sort();
const only = process.argv[2];
let failed = 0, passed = 0;

for (const f of files) {
  if (only && !f.includes(only)) continue;
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const setup = `
    package.path = "${root}/drivers/main/?.lua;${root}/tests/?.lua;" .. package.path
  `;
  lauxlib.luaL_dostring(L, to_luastring(setup));
  const code = fs.readFileSync(path.join(__dirname, f));
  const status = lauxlib.luaL_loadbuffer(L, code, null, to_luastring("@" + f)) || lua.lua_pcall(L, 0, 1, 0);
  if (status !== 0) {
    failed++;
    console.log(`FAIL ${f}\n  ${to_jsstring(lua.lua_tostring(L, -1))}`);
  } else {
    const n = lua.lua_tonumber(L, -1) || 0;
    passed += n;
    console.log(`ok   ${f} (${n} checks)`);
  }
}
console.log(failed ? `\n${failed} test file(s) failed` : `\nall passed, ${passed} checks`);
process.exit(failed ? 1 : 0);
