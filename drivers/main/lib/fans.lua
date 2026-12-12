--[[
  Extract fans (0.6.0): a light driver, a fan relay or a fan Experience button chosen on the Setup page
  (lib/devices.lua) and placed in a room on the plan.

    - Fan dwell (room.fan_dwell, minutes): while a fan in the room is running, someone is probably in the shower,
      out of the motion sensor's sight, so the room stays occupied at least this long after its last motion (in
      place of its usual vacancy time when that is shorter). Every mode: it is how long the room counts as occupied.
    - Fan run-on (room.fan_runon, minutes): Auto mode turns a fan off once its room has been empty this long with
      the fan running. The time starts when the room empties, or when the fan is turned on in an empty room, or
      when the driver starts (a restart forgets the time already run). Motion in the room starts it again from
      the next time it empties. Nothing is turned off while automation is paused, while automatic control is off
      for the room, or when the room's Automation is On only or None. The driver never turns a fan on.

  st = { since = { [fan id] = t } }     running in an empty room since t
  env:
    fans() -> { { id, room, on } }      the fans on the plan, with whether each is running now
    room(room) -> plan room             (fan_dwell, fan_runon)
    occupied(room) -> bool
    may_off(room) -> bool               Auto mode, not paused, control on for the room, its Automation allows off
    off(fan, minutes)                   send the fan its off command (and log it)
]]
local FN = {}

function FN.new() return { since = {} } end

--- seconds a room stays occupied at least because a fan in it is running (0: none running, or no fan dwell)
function FN.dwell(room, fans)
  local m = tonumber(room and room.fan_dwell)
  if not m or m <= 0 then return 0 end
  for _, f in ipairs(fans or {}) do if f.room == room.id and f.on then return m * 60 end end
  return 0
end

--- every tick: fans left running in empty rooms go off once their run-on time is up
function FN.tick(st, env, t)
  local seen = {}
  for _, f in ipairs(env.fans()) do
    seen[f.id] = true
    local r = f.room and env.room(f.room)
    local runon = r and tonumber(r.fan_runon)
    if not f.on or not runon or runon <= 0 or env.occupied(f.room) then st.since[f.id] = nil
    else
      st.since[f.id] = st.since[f.id] or t
      if t - st.since[f.id] >= runon * 60 and env.may_off(f.room) then
        env.off(f, math.floor((t - st.since[f.id]) / 60 + 0.5))
        st.since[f.id] = nil   -- (if it is still running a run-on later, it is sent again)
      end
    end
  end
  for id in pairs(st.since) do if not seen[id] then st.since[id] = nil end end
end

return FN
