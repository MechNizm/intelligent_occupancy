-- A small home for the tests: hall, kitchen, living room downstairs; landing and bedroom upstairs.
local X = {}
function X.project(mock)
  mock.add_light(201, "Hall Pendant", "Hall", 0)
  mock.add_light(202, "Kitchen Downlights", "Kitchen", 60)
  mock.add_light(203, "Living Lamp", "Living Room", 0)
  mock.add_light(204, "Landing Light", "Landing", 0)
  mock.add_sensor(301, "Hall Motion", "Hall", "0")
  mock.add_sensor(302, "Kitchen Motion", "Kitchen", "0")
  mock.add_sensor(303, "Landing Motion", "Landing", "0")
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
return X
