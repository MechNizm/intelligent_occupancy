-- Who changed a light: lights changing together in one room are a person; across rooms, a scene or programming
local T = require("t")
local R = require("lib.recorder")

local rooms = { [1] = { "studio" }, [2] = { "studio" }, [3] = { "hall" }, [4] = {} }
local function rooms_of(l) return rooms[l] end
local function tag(changes, t_end, all)
  local rec = R.new(); R.motion(rec, 0)
  for _, c in ipairs(changes) do R.light(rec, c[1], c[2], c[3], c[4]) end
  local out = {}
  for _, e in ipairs(R.ready(rec, t_end or 100, all, rooms_of)) do out[e.l] = e end
  return out, rec
end

-- a touchscreen turning off the studio's two lights together
local o = tag({ { 10, 1, 0, 100 }, { 10.4, 2, 0, 60 } })
T.eq(o[1].w, "person", "studio lights together: a person"); T.eq(o[1].g, 1, "marked as together")
T.eq(o[2].w, "person", "the other one too"); T.eq(o[2].g, 1, "together too")

-- one light alone
o = tag({ { 10, 1, 100, 0 } })
T.eq(o[1].w, "person", "one light: a person"); T.eq(o[1].g, nil, "not together")

-- lights in two rooms at once: programming or a whole-house button
o = tag({ { 10, 1, 0, 100 }, { 10.2, 3, 0, 100 } })
T.eq(o[1].w, "scene", "two rooms: scene"); T.eq(o[3].w, "scene", "both")

-- a light not in any room, with a studio light: not known to be the same room, so a scene
o = tag({ { 10, 1, 0, 100 }, { 10.2, 4, 0, 100 } })
T.eq(o[1].w, "scene", "unplaced light with it: scene")

-- without the floorplan, lights together stay a scene
local rec = R.new(); R.motion(rec, 0)
R.light(rec, 10, 1, 0, 100); R.light(rec, 10.2, 2, 0, 100)
local e = R.ready(rec, 100)
T.eq(e[1].w, "scene", "no rooms known: scene")

-- an Advanced Lighting scene ran: its lights are the scene's, even in one room
rec = R.new(); R.motion(rec, 0); R.scene(rec, 10)
R.light(rec, 10.3, 1, 100, 0); R.light(rec, 10.5, 2, 100, 0)
e = R.ready(rec, 100, false, rooms_of)
T.eq(e[1].w, "scene", "scene ran: scene"); T.eq(e[2].w, "scene", "both lights")

-- tagged in two passes (the second light arrives after the first was tagged): still seen together
rec = R.new(); R.motion(rec, 0)
R.light(rec, 10, 1, 0, 100)
R.light(rec, 11.2, 3, 0, 100)
e = R.ready(rec, 11.6, false, rooms_of)     -- light 1 is ready, light 3 not yet
T.eq(#e, 1, "first pass: one ready"); T.eq(e[1].w, "scene", "light 1 sees light 3 waiting")
e = R.ready(rec, 13, false, rooms_of)
T.eq(e[1].l, 3, "second pass: light 3"); T.eq(e[1].w, "scene", "light 3 still sees light 1")
rec = R.new(); R.motion(rec, 0)
R.light(rec, 10, 1, 0, 100); R.light(rec, 11.2, 2, 0, 100)
R.ready(rec, 11.6, false, rooms_of); e = R.ready(rec, 13, false, rooms_of)
T.eq(e[1].w, "person", "same room in two passes: a person"); T.eq(e[1].g, 1, "together")

-- nobody about: quiet, even together
rec = R.new()
R.light(rec, 1000, 1, 0, 100); R.light(rec, 1000.2, 2, 0, 100)
e = R.ready(rec, 1100, false, rooms_of)
T.eq(e[1].w, "quiet", "no motion: quiet")

-- a light marked as switched by programming: tagged so, and it doesn't make the others a scene
local prog = function(l) return l == 3 end
rec = R.new(); R.motion(rec, 0)
R.light(rec, 10, 3, 100, 0); R.light(rec, 10.2, 1, 100, 0)
e = R.ready(rec, 100, false, rooms_of, prog)
local by = {}; for _, x in ipairs(e) do by[x.l] = x end
T.eq(by[3].w, "programmed", "marked light: programmed"); T.eq(by[1].w, "person", "the other light: still a person"); T.eq(by[1].g, nil, "not together")

return T.n
