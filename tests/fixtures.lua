-- A small home for the tests: hall, kitchen, living room downstairs; landing and bedroom upstairs.
local X = {}
function X.project(mock)
  mock.add_light(201, "Hall Pendant", "Hall", 0)
  mock.add_light(202, "Kitchen Downlights", "Kitchen", 60)
  mock.add_light(203, "Living Lamp", "Living Room", 0)
  mock.add_light(204, "Landing Light", "Landing", 0)
  mock.add_sensor(301, "Hall Motion", "Hall", "1")      -- STATE 1: clear (0 is motion)
  mock.add_sensor(302, "Kitchen Motion", "Kitchen", "1")
  mock.add_sensor(303, "Landing Motion", "Landing", "1")
end
local function rect(x, y, w, h) return { { x, y }, { x + w, y }, { x + w, y + h }, { x, y + h } } end
function X.plan()
  return {
    version = 1, rev = 0, grid = 0.25,
    floors = { { id = "f1", name = "Ground", w = 20, h = 12 }, { id = "f2", name = "First", w = 20, h = 12 } },
    rooms = {
      { id = "hall", floor = "f1", name = "Hall", type = "hall", color = "#8899aa", points = rect(0, 0, 3, 8) },
      { id = "kit", floor = "f1", name = "Kitchen", type = "kitchen", color = "#aa8866", points = rect(3, 0, 5, 4) },
      { id = "liv", floor = "f1", name = "Living Room", type = "living", color = "#66aa88", points = rect(3, 4, 5, 4) },
      { id = "land", floor = "f2", name = "Landing", type = "hall", color = "#8899aa", points = rect(0, 0, 3, 4) },
    },
    openings = {
      { id = "o1", type = "door", floor = "f1", x = 3, y = 2, rooms = { "hall", "kit" } },
      { id = "o2", type = "arch", floor = "f1", x = 3, y = 6, rooms = { "hall", "liv" } },
      { id = "o3", type = "stairs", floor = "f1", x = 1, y = 7, rooms = { "hall", "land" } },
    },
    devices = {
      { id = 201, kind = "light", floor = "f1", x = 1.5, y = 4, room = "hall" },
      { id = 202, kind = "light", floor = "f1", x = 5, y = 2, room = "kit", light_type = "dimmer" },
      { id = 203, kind = "light", floor = "f1", x = 5, y = 6, room = "liv", light_type = "switch" },
      { id = 204, kind = "light", floor = "f2", x = 1.5, y = 2, room = "land" },
      { id = 301, kind = "sensor", floor = "f1", x = 1.5, y = 1, radius = 4, covers = { "hall" } },
      { id = 302, kind = "sensor", floor = "f1", x = 7, y = 1, radius = 4, covers = { "kit", "liv" } },
      { id = 303, kind = "sensor", floor = "f2", x = 1, y = 1, radius = 3, covers = { "land" } },
    },
  }
end

--- Weekday mornings for `days` weekdays through the real driver (Record mode must be on): down the stairs, the
--- hall, breakfast in the kitchen, out. Starts the morning after mock.clock; leaves the clock the next day.
function X.mornings(mock, days)
  local function at(h, m)
    local d = os.date("*t", mock.clock)
    local t = os.time({ year = d.year, month = d.month, day = d.day, hour = h, min = m, sec = 0 })
    if t > mock.clock then mock.jump(t - mock.clock) end
  end
  local function wait(s) mock.jump(s); S._internal.learn_tick() end
  local function motion(id) mock.set_var(id, 1000, "0"); wait(4); mock.set_var(id, 1000, "1") end   -- 0 = motion, 1 = clear
  local function light(id, lvl) mock.set_var(id, 1001, tostring(lvl)); mock.advance(3) end
  local function next_day() local d = os.date("*t", mock.clock); mock.jump(os.time({ year = d.year, month = d.month, day = d.day + 1, hour = 6 }) - mock.clock); S._internal.learn_tick() end
  for day = 1, days do
    while os.date("*t", mock.clock).wday == 1 or os.date("*t", mock.clock).wday == 7 do next_day() end
    at(7, 30)
    motion(303); wait(2); light(204, 40)
    wait(8); motion(301); wait(1); light(201, 80)
    wait(5); light(204, 0)
    wait(10); motion(302); wait(2); light(202, 100)
    for _ = 1, 6 do wait(150); motion(302) end
    wait(20); light(202, 0)
    wait(5); motion(301); wait(5); light(201, 0)
    wait(1200); S._internal.learn_tick()
    next_day()
  end
  return { at = at, wait = wait, motion = motion, light = light, next_day = next_day }
end

return X
