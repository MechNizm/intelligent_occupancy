--[=[
  The floorplan: floors, rooms (polygons in metres), openings between rooms (doors, archways, stairs) and the
  lights and motion sensors placed on it. The Setup page edits the whole document and saves it in one piece;
  this module checks what arrives (clean) and works out whether Record mode could start (checks).

  floorplan = {
    version = 1, rev = <n, +1 each save>, grid = 0.25,
    floors   = [ { id, name, w, h, image = { on, opacity, x, y, w, h } } ],
    rooms    = [ { id, floor, name, type, color, points = [[x,y],...], manual_only, island_ok,
                   via = <room id: no sensor of its own, watched through that neighbouring room's sensor>,
                   dwell = <minutes it stays occupied at least, or null>, until_exit, exit_max = <minutes>,
                   ahead = <Light ahead slider 0-100, or null>,
                   c4room = <Control4 room device id for its audio and video; 0 = none; null = the room of the same name>,
                   marks = { name = [x,y], av = [x,y], ctl = [x,y] } (each optional: moved by hand; null = all in their default places) } ],
  Rooms whose edges meet (no gap between them) are one open-plan space and are joined with no door; a gap between
  two rooms' edges is a wall, and needs a door, archway or stairs to join them.
    openings = [ { id, type = door|sliding|garage|arch|stairs, floor, x, y, rooms = [roomA, roomB], width, swing, hinge } ],
    scenes   = [ { agent = <Advanced Lighting agent id>, id = <scene id>, name, room, shared = [ids] } ],
    devices  = [ { id = <Control4 device id>, kind = light|sensor, floor, x, y, room, shared = [ids],
                   light_type = dimmer|switch|colour, programmed (lights: switched by the home's own programming), radius, cone, dir, covers = [ids], covers_auto, invert,
                   hold (sensors: seconds, or null = learned) } ],
               contact sensors (kind = contact): opening = <opening id> (a door reed) or room (a cupboard, a pantry), invert
               extract fans (kind = fan, 0.6.0): room (where it is placed), invert (reports running the other way round)
    rooms also have fan_dwell = <minutes it stays occupied at least while a fan in it runs, or null> and
    fan_runon = <minutes a fan is left running once the room is empty before Auto mode turns it off, or null = never>
  }
  Room, floor and opening ids are strings made by the page and never reused, so programming that names a room
  (phase 2) keeps working when rooms are renamed or reordered.
]=]
local J = require("lib.json")

local F = {}

F.LIMITS = { floors = 8, rooms = 250, points = 64, openings = 600, devices = 600, scenes = 400, name = 40 }
F.ROOM_TYPES = { bedroom = true, bathroom = true, hall = true, kitchen = true, living = true, outside = true, other = true }
F.OPENING_TYPES = { door = true, sliding = true, garage = true, arch = true, stairs = true }
F.LIGHT_TYPES = { dimmer = true, switch = true, colour = true }

function F.empty()
  return { version = 1, rev = 0, grid = 0.25,
    floors = J.array({ { id = "f1", name = "Ground", w = 20, h = 14, image = { on = false, opacity = 0.5, x = 0, y = 0, w = 20, h = 14 } } }),
    rooms = J.array({}), openings = J.array({}), devices = J.array({}), scenes = J.array({}) }
end

local function num(v, lo, hi, def)
  v = tonumber(v)
  if not v or v ~= v or v == math.huge or v == -math.huge then return def end
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end
local function id_of(v)
  v = tostring(v or "")
  if v:match("^[%w_%-]+$") and #v <= 32 then return v end
  return nil
end
local function name_of(v, def)
  v = tostring(v or ""):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if v == "" then return def end
  if #v > F.LIMITS.name then v = v:sub(1, F.LIMITS.name) end
  return v
end
local function list(t) return type(t) == "table" and t or {} end

--- Check and tidy a floorplan from the page. Returns fp or nil, error text.
function F.clean(raw)
  if type(raw) ~= "table" then return nil, "No floorplan" end
  local fp = { version = 1, rev = math.floor(num(raw.rev, 0, 1e9, 0)), grid = num(raw.grid, 0.05, 2, 0.25),
    floors = J.array({}), rooms = J.array({}), openings = J.array({}), devices = J.array({}), scenes = J.array({}) }
  local floors, rooms = {}, {}
  for _, f in ipairs(list(raw.floors)) do
    local id = id_of(f.id)
    if id and not floors[id] then
      if #fp.floors >= F.LIMITS.floors then return nil, "Too many floors (at most " .. F.LIMITS.floors .. ")" end
      local w, h = num(f.w, 2, 200, 20), num(f.h, 2, 200, 14)
      local im = type(f.image) == "table" and f.image or {}
      fp.floors[#fp.floors + 1] = { id = id, name = name_of(f.name, "Floor"), w = w, h = h,
        image = { on = im.on == true, opacity = num(im.opacity, 0, 1, 0.5), x = num(im.x, -200, 200, 0), y = num(im.y, -200, 200, 0),
                  w = num(im.w, 0.5, 400, w), h = num(im.h, 0.5, 400, h) } }
      floors[id] = true
    end
  end
  if #fp.floors == 0 then return nil, "The floorplan needs at least one floor" end
  for _, r in ipairs(list(raw.rooms)) do
    local id = id_of(r.id)
    if id and not rooms[id] and floors[tostring(r.floor)] then
      if #fp.rooms >= F.LIMITS.rooms then return nil, "Too many rooms (at most " .. F.LIMITS.rooms .. ")" end
      local pts = J.array({})
      for _, p in ipairs(list(r.points)) do
        if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) then pts[#pts + 1] = J.array({ num(p[1], -10, 400, 0), num(p[2], -10, 400, 0) }) end
      end
      if #pts > F.LIMITS.points then return nil, "Room " .. name_of(r.name, id) .. " has too many corners" end
      if #pts >= 3 then
        local color = tostring(r.color or "")
        fp.rooms[#fp.rooms + 1] = { id = id, floor = tostring(r.floor), name = name_of(r.name, "Room"),
          type = F.ROOM_TYPES[r.type] and r.type or "other", color = color:match("^#%x%x%x%x%x%x$") and color or "#6c8ebf",
          points = pts, manual_only = r.manual_only == true, island_ok = r.island_ok == true,
          via = id_of(r.via) or J.null,
          -- sitting still: stays occupied at least dwell minutes (null = learned); until_exit: until someone is seen
          -- walking out, for at most exit_max minutes (lib/tracker.lua)
          dwell = (tonumber(r.dwell) and tonumber(r.dwell) >= 1 and tonumber(r.dwell) <= 240) and math.floor(tonumber(r.dwell) + 0.5) or J.null,
          until_exit = r.until_exit == true,
          -- extract fans (0.6.0): stays occupied at least fan_dwell minutes while a fan in it runs (in the shower);
          -- Auto mode turns a fan off once the room has been empty fan_runon minutes (null: neither)
          fan_dwell = (tonumber(r.fan_dwell) and tonumber(r.fan_dwell) >= 1 and tonumber(r.fan_dwell) <= 240) and math.floor(tonumber(r.fan_dwell) + 0.5) or J.null,
          fan_runon = (tonumber(r.fan_runon) and tonumber(r.fan_runon) >= 1 and tonumber(r.fan_runon) <= 240) and math.floor(tonumber(r.fan_runon) + 0.5) or J.null,
          -- Auto mode (0.4.1): automation full | off_only | on_only | none; vacancy_all: a vacancy turns off every
          -- light, not only those the driver turned on; night (bedrooms unless set) and after_dark (outside rooms
          -- unless set): true / false, null = by the room's type (lib/auto.lua AU.room_policy)
          automation = ({ full = true, off_only = true, on_only = true, none = true })[r.automation] and r.automation or "full",
          vacancy_all = r.vacancy_all == true,
          -- dark_ends (0.6.20): turned dark by hand, the visit ends (true) or it stays dark until empty (false); null =
          -- by the room's type (bedrooms stay dark)
          night = J.null, after_dark = J.null, dark_ends = J.null,   -- (set below: false must survive)
          -- Light ahead (Auto mode, lib/shadow.lua SH.threshold): 0 only once someone is in it, up to 100 lit ahead
          -- whenever they might be heading here; null = the home's Prediction Confidence
          ahead = (tonumber(r.ahead) and tonumber(r.ahead) >= 0 and tonumber(r.ahead) <= 100) and math.floor(tonumber(r.ahead) + 0.5) or J.null,
          exit_max = (tonumber(r.exit_max) and tonumber(r.exit_max) >= 15 and tonumber(r.exit_max) <= 720) and math.floor(tonumber(r.exit_max) + 0.5) or 240,
          -- the Control4 room whose audio and video it shows (lib/avrooms.lua): a device id, 0 = none, null = same name
          c4room = (tonumber(r.c4room) and tonumber(r.c4room) >= 0 and tonumber(r.c4room) < 1e9) and math.floor(tonumber(r.c4room)) or J.null,
          marks = J.null }
        local room = fp.rooms[#fp.rooms]
        if type(r.night) == "boolean" then room.night = r.night end
        if type(r.after_dark) == "boolean" then room.after_dark = r.after_dark end
        if type(r.dark_ends) == "boolean" then room.dark_ends = r.dark_ends end
        -- where the room's name, AV icons and control badge are drawn, when moved by hand (metres; missing = the default place)
        local m = type(r.marks) == "table" and r.marks or {}
        local marks, any = {}, false
        for _, k in ipairs({ "name", "av", "ctl" }) do
          local q = m[k]
          if type(q) == "table" and tonumber(q[1]) and tonumber(q[2]) then marks[k] = J.array({ num(q[1], -10, 400, 0), num(q[2], -10, 400, 0) }); any = true end
        end
        if any then fp.rooms[#fp.rooms].marks = marks end
        rooms[id] = fp.rooms[#fp.rooms]
      end
    end
  end
  local seen = {}
  for _, o in ipairs(list(raw.openings)) do
    local id = id_of(o.id)
    local rs = list(o.rooms)
    local a, b = tostring(rs[1] or ""), tostring(rs[2] or "")
    if id and not seen[id] and rooms[a] and rooms[b] and a ~= b and floors[tostring(o.floor)] then
      if #fp.openings >= F.LIMITS.openings then return nil, "Too many openings" end
      fp.openings[#fp.openings + 1] = { id = id, type = F.OPENING_TYPES[o.type] and o.type or "door", floor = tostring(o.floor),
        x = num(o.x, -10, 400, 0), y = num(o.y, -10, 400, 0), rooms = J.array({ a, b }),
        -- how it is drawn: width (m, 0 = the usual for its type), swing / hinge = 1 or -1 (flipped)
        width = (tonumber(o.width) or 0) > 0 and num(o.width, 0.4, 6, 0.9) or 0, swing = o.swing == -1 and -1 or 1, hinge = o.hinge == -1 and -1 or 1 }
      seen[id] = true
    end
  end
  for _, r in ipairs(fp.rooms) do if r.via ~= J.null and (not rooms[r.via] or r.via == r.id) then r.via = J.null end end
  local devs = {}
  local function room_list(t)
    local out = J.array({})
    for _, x in ipairs(list(t)) do if rooms[tostring(x)] then out[#out + 1] = tostring(x) end end
    return out
  end
  for _, d in ipairs(list(raw.devices)) do
    local id = tonumber(d.id)
    local key = id and (tostring(math.floor(id)) .. ":" .. tostring(d.kind)) or nil
    if id and id > 0 and (d.kind == "light" or d.kind == "sensor" or d.kind == "contact" or d.kind == "fan") and floors[tostring(d.floor)] and not devs[key] then
      if #fp.devices >= F.LIMITS.devices then return nil, "Too many devices" end
      local x = { id = math.floor(id), kind = d.kind, floor = tostring(d.floor), x = num(d.x, -10, 400, 0), y = num(d.y, -10, 400, 0),
        room = rooms[tostring(d.room or "")] and tostring(d.room) or J.null }
      if d.kind == "light" then
        x.light_type = F.LIGHT_TYPES[d.light_type] and d.light_type or "dimmer"
        x.shared = room_list(d.shared)
        x.programmed = d.programmed == true
      elseif d.kind == "fan" then
        x.invert = d.invert == true
      elseif d.kind == "contact" then
        x.opening = seen[tostring(d.opening or "")] and tostring(d.opening) or J.null
        x.opening_auto = d.opening_auto ~= false
        x.invert = d.invert == true
      else
        x.radius = num(d.radius, 0.5, 30, 4)
        x.cone = num(d.cone, 30, 360, 360)
        x.dir = num(d.dir, -360, 720, 0) % 360
        x.covers = room_list(d.covers)
        x.covers_auto = d.covers_auto ~= false   -- worked out from the circle; false once the installer ticks rooms by hand
        x.invert = d.invert == true
        -- seconds it keeps showing motion after it last saw someone; null = learned (lib/model.lua)
        local h = tonumber(d.hold)
        x.hold = (h and h >= 0 and h <= 600) and math.floor(h + 0.5) or J.null
      end
      fp.devices[#fp.devices + 1] = x
      devs[key] = true
    end
  end
  local sc = {}
  for _, x in ipairs(list(raw.scenes)) do
    local agent, id = tonumber(x.agent), tonumber(x.id)
    if agent and agent > 0 and id and id >= 0 and id < 100000 and id == math.floor(id) then
      local k = math.floor(agent) .. ":" .. id
      if not sc[k] then
        if #fp.scenes >= F.LIMITS.scenes then return nil, "Too many scenes" end
        fp.scenes[#fp.scenes + 1] = { agent = math.floor(agent), id = id, name = name_of(x.name, "Scene " .. id),
          room = rooms[tostring(x.room or "")] and tostring(x.room) or J.null, shared = room_list(x.shared) }
        sc[k] = true
      end
    end
  end
  return fp
end

F.TOUCH = 0.03      -- m: edges this close are the same line (rooms drawn against each other)
F.TOUCH_MIN = 0.3   -- m: and they share at least this much of it

-- do edges a-b and c-d lie on one line, sharing at least TOUCH_MIN of it?
local function shared(a, b, c, d)
  local dx, dy = b[1] - a[1], b[2] - a[2]
  local len = math.sqrt(dx * dx + dy * dy)
  if len < F.TOUCH_MIN then return false end
  local ux, uy = dx / len, dy / len
  local function off(p) return math.abs((p[1] - a[1]) * uy - (p[2] - a[2]) * ux) end
  if off(c) > F.TOUCH or off(d) > F.TOUCH then return false end
  local t1, t2 = (c[1] - a[1]) * ux + (c[2] - a[2]) * uy, (d[1] - a[1]) * ux + (d[2] - a[2]) * uy
  local lo, hi = math.max(0, math.min(t1, t2)), math.min(len, math.max(t1, t2))
  return hi - lo >= F.TOUCH_MIN
end
local function bbox(pts)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, p in ipairs(pts) do x0 = math.min(x0, p[1]); y0 = math.min(y0, p[2]); x1 = math.max(x1, p[1]); y1 = math.max(y1, p[2]) end
  return x0, y0, x1, y1
end

--- Rooms on the same floor whose edges meet: open plan. Returns a list of { a, b } room id pairs.
function F.open_pairs(fp)
  local out, rs = {}, fp.rooms
  local boxes = {}
  for i, r in ipairs(rs) do boxes[i] = { bbox(r.points) } end
  for i = 1, #rs do
    for j = i + 1, #rs do
      local a, b = rs[i], rs[j]
      local A, Bx = boxes[i], boxes[j]
      if a.floor == b.floor and A[1] <= Bx[3] + F.TOUCH and Bx[1] <= A[3] + F.TOUCH and A[2] <= Bx[4] + F.TOUCH and Bx[2] <= A[4] + F.TOUCH then
        local found = false
        for k = 1, #a.points do
          local p, q = a.points[k], a.points[k % #a.points + 1]
          for m = 1, #b.points do
            if shared(p, q, b.points[m], b.points[m % #b.points + 1]) then found = true; break end
          end
          if found then break end
        end
        if found then out[#out + 1] = { a.id, b.id } end
      end
    end
  end
  return out
end

--- Rooms joined by openings (stairs across floors) or open plan. Returns { [roomId] = { [otherId] = true } }
function F.graph(fp)
  local g = {}
  for _, r in ipairs(fp.rooms) do g[r.id] = {} end
  for _, o in ipairs(fp.openings) do
    local a, b = o.rooms[1], o.rooms[2]
    if g[a] and g[b] then g[a][b] = true; g[b][a] = true end
  end
  for _, pr in ipairs(F.open_pairs(fp)) do g[pr[1]][pr[2]] = true; g[pr[2]][pr[1]] = true end
  return g
end

-- groups of rooms that reach each other, biggest first
function F.groups(fp)
  local g, seen, out = F.graph(fp), {}, {}
  for _, r in ipairs(fp.rooms) do
    if not seen[r.id] then
      local grp, stack = {}, { r.id }
      seen[r.id] = true
      while #stack > 0 do
        local x = table.remove(stack)
        grp[#grp + 1] = x
        for y in pairs(g[x]) do if not seen[y] then seen[y] = true; stack[#stack + 1] = y end end
      end
      out[#out + 1] = grp
    end
  end
  table.sort(out, function(a, b) return #a > #b end)
  return out
end

local function plural(n, one, many) return string.format("%d %s", n, n == 1 and one or (many or one .. "s")) end
local function names(fp, ids)
  local by, out = {}, {}
  for _, r in ipairs(fp.rooms) do by[r.id] = r.name end
  for i, id in ipairs(ids) do
    if i > 4 then out[#out + 1] = "and " .. (#ids - 4) .. " more"; break end
    out[#out + 1] = by[id] or id
  end
  return table.concat(out, ", ")
end

--- What stops Record mode from starting (blocks) and what only deserves a look (warnings).
--- known: { [id] = { kind, name } } devices in the project; live: { [id] = { seen = bool } }
--- Returns { ready = bool, blocks = [ {text, room?, device?} ], warnings = [...], summary = text }
function F.checks(fp, known, live)
  known, live = known or {}, live or {}
  local blocks, warnings = J.array({}), J.array({})
  local function add(t, text, extra) local x = extra or {}; x.text = text; t[#t + 1] = x end
  if #fp.rooms == 0 then add(blocks, "Draw at least one room.") end
  local lights_in, covered, opened, door_watched = {}, {}, {}, {}
  for _, o in ipairs(fp.openings) do opened[o.rooms[1]] = true; opened[o.rooms[2]] = true end
  for _, pr in ipairs(F.open_pairs(fp)) do opened[pr[1]] = true; opened[pr[2]] = true end
  local placed_lights, placed_sensors, placed_contacts = 0, 0, 0
  for _, d in ipairs(fp.devices) do
    local k = known[d.id]
    if k and k.kind and k.kind ~= d.kind then k = nil end   -- (a light that has been chosen as a fan since)
    local label = (k and k.name) or ("Device " .. d.id)
    if not k then
      add(blocks, label .. " isn't a " .. (d.kind == "light" and "light" or d.kind == "contact" and "contact sensor" or d.kind == "fan" and "chosen extract fan" or "motion sensor") .. " in this project any more. Remove it from the plan or add it back"
        .. (d.kind == "light" and " (a light chosen as an extract fan is placed as the fan instead)" or "") .. ".", { device = d.id })
    end
    if d.kind == "fan" then
      if not (d.room and d.room ~= J.null) then add(warnings, label .. " isn't inside a room.", { device = d.id }) end
    elseif d.kind == "contact" then
      placed_contacts = placed_contacts + 1
      -- a door reed watches the rooms either side of its door; one in a room (a pantry door) watches that room
      local o
      for _, x in ipairs(fp.openings) do if x.id == d.opening then o = x end end
      if o then door_watched[o.rooms[1]] = true; door_watched[o.rooms[2]] = true
      elseif d.room and d.room ~= J.null then covered[d.room] = true
      else add(warnings, label .. " isn't on a door or in a room.", { device = d.id }) end
      if k and not (live[d.id] and live[d.id].seen) then add(warnings, label .. " hasn't reported yet. Open and close its door.", { device = d.id }) end
    elseif d.kind == "light" then
      placed_lights = placed_lights + 1
      if d.room ~= J.null and d.room then lights_in[d.room] = true else add(warnings, label .. " isn't inside a room.", { device = d.id }) end
      for _, r in ipairs(d.shared or {}) do lights_in[r] = true end
    else
      placed_sensors = placed_sensors + 1
      if #(d.covers or {}) == 0 then add(warnings, label .. " doesn't cover any room.", { device = d.id })
      else for _, r in ipairs(d.covers) do covered[r] = true end end
      if k and not (live[d.id] and live[d.id].seen) then
        add(blocks, label .. " hasn't reported yet. Check it is online, then walk past it.", { device = d.id })
      end
    end
  end
  for _, x in ipairs(fp.scenes or {}) do
    if x.room and x.room ~= J.null then lights_in[x.room] = true end
    for _, r in ipairs(x.shared or {}) do lights_in[r] = true end
  end
  local g = F.graph(fp)
  local name_of_room = {}
  for _, r in ipairs(fp.rooms) do name_of_room[r.id] = r.name end
  for _, r in ipairs(fp.rooms) do
    local via = r.via ~= J.null and r.via or nil
    if lights_in[r.id] and not covered[r.id] and not r.manual_only then
      if door_watched[r.id] then
        -- fine: a contact sensor on its door sees people go in and out
      elseif via and covered[via] and g[r.id][via] then
        -- fine: watched through the neighbouring room's sensor
      elseif via and not g[r.id][via] then
        add(blocks, r.name .. " is watched through " .. (name_of_room[via] or "?") .. ", but no door or opening joins them. Add one, or choose another room.", { room = r.id })
      elseif via then
        add(blocks, r.name .. " is watched through " .. (name_of_room[via] or "?") .. ", which has no motion sensor either.", { room = r.id })
      else
        add(blocks, r.name .. " has lights but no motion sensor covering it. Add a sensor, choose a neighbouring room it's watched through, or mark it Manual only.", { room = r.id })
      end
    end
  end
  local groups = F.groups(fp)
  for i = 2, #groups do
    local all_ok = true
    for _, id in ipairs(groups[i]) do
      for _, r in ipairs(fp.rooms) do if r.id == id and not r.island_ok then all_ok = false end end
    end
    if not all_ok then
      add(blocks, "No door, archway or stairs joins " .. names(fp, groups[i]) .. " to the rest of the home. Add an opening, or mark "
        .. (#groups[i] == 1 and "the room" or "these rooms") .. " Not connected.", { room = groups[i][1] })
    end
  end
  for _, x in ipairs(fp.scenes or {}) do
    if not x.room or x.room == J.null then add(warnings, "Scene " .. x.name .. " isn't in a room, so the driver won't use it.", {}) end
  end
  for _, r in ipairs(fp.rooms) do
    if not opened[r.id] and r.island_ok and #fp.rooms > 1 then add(warnings, r.name .. " has no openings, so it won't be part of any path.", { room = r.id }) end
  end
  local summary
  if #blocks == 0 then summary = "Ready for Record" .. (#warnings > 0 and (" (" .. plural(#warnings, "warning") .. ")") or "")
  else summary = plural(#blocks, "problem") .. " to fix before Record" end
  return { ready = #blocks == 0, blocks = blocks, warnings = warnings, summary = summary,
           counts = { rooms = #fp.rooms, openings = #fp.openings, lights = placed_lights, sensors = placed_sensors, contacts = placed_contacts, floors = #fp.floors } }
end

return F
