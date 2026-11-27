--[[
  Room audio and video: is a room's AV on, and is it playing sound, a picture, or both?

  Ported from the Energy Dashboard driver (energy_monitoring, lib/rooms.lua), where the variable names and ids and
  the bindings below were confirmed on a controller:
    - every Control4 room is a device of its own (the room proxy), driver file roomdevice.c4i;
    - its variables, matched exactly by name, else by id (other room variables have similar names:
      HAS_DISCRETE_VOLUME, CURRENT_VIDEO_AUDIO_DEVICE, PLAYING_AUDIO_DEVICE... and must not be mistaken for these):
        CURRENT_SELECTED_DEVICE 1000   the source in use (a device id; 0 = nothing)
        CURRENT_AUDIO_DEVICE    1001   the audio source (0 = none)
        CURRENT_VIDEO_DEVICE    1002   the video source (0 = none)
        POWER_STATE             1010   on / off
    - its bindings say what it has: 1 = the video endpoint (the TV), 2-5 = the audio endpoints (amplifier,
      receiver; the TV itself where it plays the sound).
  Plan rooms are linked to Control4 rooms on the Setup page (floorplan room field c4room: a device id, 0 = not
  linked, empty = the Control4 room with the same name). Nothing here sends a command.
]]
local A = {}

A.C4I = "roomdevice.c4i"
A.VARS = { selected = { "CURRENT_SELECTED_DEVICE", 1000 }, audio = { "CURRENT_AUDIO_DEVICE", 1001 },
  video = { "CURRENT_VIDEO_DEVICE", 1002 }, power = { "POWER_STATE", 1010 } }   -- (CURRENT_VOLUME 1011 isn't needed)
A.VIDEO_BINDING = 1
A.AUDIO_BINDINGS = { 2, 3, 4, 5 }

local function lower(x) return tostring(x or ""):lower() end
local function onoff(v)
  local s = lower(v)
  if s == "on" or s == "true" or s == "1" then return true end
  if s == "off" or s == "false" or s == "0" then return false end
  return nil
end

--- the room's state from its raw values { selected, audio, video, power } (strings or numbers, nil = not read).
--- Returns { on = true / false / nil (not known), source, audio, video (device ids or nil) }
function A.read(raw)
  raw = raw or {}
  local r = { power = onoff(raw.power), selected = tonumber(raw.selected), audio = tonumber(raw.audio),
    video = tonumber(raw.video) }
  local function src(x) return x and x > 0 and x or nil end
  r.source = src(r.selected) or src(r.video) or src(r.audio)
  if r.power ~= nil then r.on = r.power
  elseif r.selected ~= nil or r.audio ~= nil or r.video ~= nil then r.on = r.source ~= nil end
  r.audio, r.video = src(r.audio), src(r.video)
  if r.on == false then r.source, r.audio, r.video = nil, nil, nil end
  return r
end

--- what a room has, from its bindings. provider(binding) -> the device bound there, or nil.
--- Returns "av", "video", "audio" or "none" (a TV playing its own sound is video only).
function A.kind(provider)
  local video = provider(A.VIDEO_BINDING)
  local n, seen = 0, {}
  for _, b in ipairs(A.AUDIO_BINDINGS) do
    local d = provider(b)
    if d and d ~= video and not seen[d] then seen[d] = true; n = n + 1 end
  end
  return video and (n > 0 and "av" or "video") or (n > 0 and "audio" or "none")
end

--- which icons light up: { tv = bool, speaker = bool }. kind: from A.kind, or nil when bindings can't be read.
---   TV:      a video source is on.
---   Speaker: an audio source of its own (music; not the sound of the video source), or the video's sound
---            through separate speakers (kind "av"), or a room with only speakers that is on.
---   On with no source known: whatever the room has (both when that isn't known).
function A.icons(st, kind)
  if not st or st.on ~= true then return { tv = false, speaker = false } end
  local tv = st.video ~= nil
  local speaker = (st.audio ~= nil and st.audio ~= st.video) or (tv and kind == "av") or kind == "audio"
  if kind == "video" and not tv and st.audio then tv = true; speaker = false end   -- a TV-only room playing music: on its TV
  if not tv and not speaker then
    tv = kind ~= "audio"
    speaker = kind ~= "video"
  end
  return { tv = tv, speaker = speaker }
end

local function norm(s) return lower(s):gsub("[^%w]", "") end

--- the Control4 room a plan room is linked to: its c4room, else the one project room with the same name.
--- rooms: { { id, name } }. Returns the room, and "set" / "name" (how it was found), or nil.
function A.link(plan_room, rooms)
  local want = tonumber(plan_room.c4room)
  if want == 0 then return nil end
  if want then
    for _, r in ipairs(rooms) do if r.id == want then return r, "set" end end
    return nil
  end
  local n, hit = norm(plan_room.name), nil
  if n == "" then return nil end
  for _, r in ipairs(rooms) do
    if norm(r.name) == n then
      if hit then return nil end   -- two with that name: choose one on the Setup page
      hit = r
    end
  end
  return hit, hit and "name" or nil
end

return A
