#!/bin/sh
# Runs the Lua tests under real Lua 5.1, the controller's version (fengari in run.js is Lua 5.3, which accepts
# things 5.1 refuses, such as [[ inside a --[[ comment). Needs lua5.1 and luac5.1 (apt-get install lua5.1).
cd "$(dirname "$0")/.." || exit 1
fail=0
for f in drivers/main/driver.lua drivers/main/lib/*.lua drivers/control/driver.lua; do luac5.1 -p "$f" || fail=1; done
cd tests || exit 1
for f in test_*.lua; do
  out=$(lua5.1 -e 'package.path="../drivers/main/?.lua;./?.lua;"..package.path' -e "local n = dofile('$f'); io.stderr:write('ok   $f (' .. tostring(n) .. ' checks)\n')" 2>&1 >/dev/null | grep -v '^\[Occupancy')
  case "$out" in "ok   "*) echo "$out" ;; *) echo "FAIL $f"; echo "$out" | head -8; fail=1 ;; esac
done
[ $fail -eq 0 ] && echo "all passed under Lua 5.1" || { echo "failed under Lua 5.1"; exit 1; }
