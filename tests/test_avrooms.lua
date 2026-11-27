-- Room audio and video: plan rooms linked to Control4 rooms light a TV and / or speaker while their AV is on
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local A = require("lib.avrooms")

-- the module on its own
T.eq(A.read({ power = "0", selected = "0", audio = "0", video = "0" }).on, false, "off")
local st = A.read({ power = "1", selected = "61", audio = "61", video = "61" })
T.eq(st.on, true, "on"); T.eq(st.video, 61, "video source")
T.eq(A.read({ selected = "70", audio = "70", video = "0" }).on, true, "on from its source when POWER_STATE is missing")
T.eq(A.read({}).on, nil, "not known")
local ic = A.icons(st, "av"); T.ok(ic.tv and ic.speaker, "TV through the receiver: both")
ic = A.icons(st, "video"); T.ok(ic.tv and not ic.speaker, "TV on its own: the TV")
ic = A.icons(A.read({ power = "1", selected = "70", audio = "70", video = "0" }), "av"); T.ok(ic.speaker and not ic.tv, "music: the speaker")
ic = A.icons(A.read({ power = "1", selected = "70", audio = "70", video = "0" }), "audio"); T.ok(ic.speaker and not ic.tv, "music in a speaker-only room")
ic = A.icons(A.read({ power = "1" }), nil); T.ok(ic.speaker and ic.tv, "on, nothing else known: both")
ic = A.icons(A.read({ power = "0" }), "av"); T.ok(not ic.speaker and not ic.tv, "off: neither")
T.eq(A.kind(function(b) return ({ [1] = 81, [2] = 82 })[b] end), "av", "TV and receiver")
T.eq(A.kind(function(b) return ({ [1] = 81, [2] = 81 })[b] end), "video", "a TV playing its own sound")
T.eq(A.kind(function(b) return ({ [3] = 82 })[b] end), "audio", "speakers only")
local rooms = { { id = 10, name = "Living Room" }, { id = 11, name = "Kitchen" }, { id = 12, name = "Den" }, { id = 13, name = "den" } }
T.eq(A.link({ name = "living room" }, rooms).id, 10, "linked by name, any case")
T.eq(A.link({ name = "Den" }, rooms), nil, "two rooms of that name: not guessed")
T.eq(A.link({ name = "Hall", c4room = 11 }, rooms).id, 11, "chosen by hand")
T.eq(A.link({ name = "Kitchen", c4room = 0 }, rooms), nil, "turned off")

-- through the driver
X.project(mock)
mock.add_room(601, "Living Room", { video = 81, audio = { 82 } })   -- a TV and a receiver
mock.add_room(602, "Kitchen", { audio = { 83 } })                   -- ceiling speakers
mock.add_room(603, "Study", { video = 84 })
local St = require("lib.store")
local FP = require("lib.floorplan")
St.save("floorplan", FP.clean(X.plan()), mock.clock - 60)
mock.boot()

local _, s = mock.api("GET", "/api/state")
T.eq(#s.c4rooms, 3, "the project's rooms listed"); T.eq(s.c4rooms[1].name, "Kitchen", "by name")
T.eq(s.c4rooms[1].kind, "audio", "what each has")
T.ok(mock.listening["601:1002"] and mock.listening["602:1010"], "linked rooms watched")
T.ok(mock.listening["603:1002"] == nil, "a room on no plan room isn't")
T.eq(s.live["av:liv"].on, false, "living room off"); T.eq(s.live["av:liv"].kind, "av", "with TV and speakers")
T.ok(s.live["av:hall"] == nil, "the hall has no Control4 room")

-- the TV goes on
local _, lv = mock.api("GET", "/api/live")
local key = lv.key
mock.room_av(601, { video = 61 })
_, lv = mock.api("GET", "/api/live?key=" .. key)
T.ok(lv.same == nil, "the page hears about it")
T.ok(lv.live["av:liv"].on and lv.live["av:liv"].tv and lv.live["av:liv"].speaker, "TV and speaker lit")
T.eq(mock.vars["AV_ON_ROOMS"], "Living Room", "programming variable")
-- music in the kitchen
mock.room_av(602, { audio = 70 })
_, lv = mock.api("GET", "/api/live")
T.ok(lv.live["av:kit"].speaker and not lv.live["av:kit"].tv, "kitchen speaker lit")
T.eq(mock.vars["AV_ON_ROOMS"], "Kitchen, Living Room", "both rooms")
-- the living room off, missed by its listener, caught by the 5-minute read
mock.room_av(601, {}, true)
mock.advance(301)
_, lv = mock.api("GET", "/api/live")
T.eq(lv.live["av:liv"].on, false, "off again"); T.eq(lv.live["av:liv"].tv, false, "TV dark")

-- a room linked by hand, another unlinked
local fp = X.plan()
fp.rooms[1].c4room = 603    -- the hall shows the study's AV
fp.rooms[2].c4room = 0      -- the kitchen shows none
mock.api("PUT", "/api/floorplan", { floorplan = fp, force = true })
_, s = mock.api("GET", "/api/state")
T.eq(s.floorplan.rooms[1].c4room, 603, "the link is saved")
T.eq(s.live["av:hall"].c4, 603, "hall linked by hand"); T.eq(s.live["av:hall"].kind, "video", "a TV")
T.ok(s.live["av:kit"] == nil, "kitchen unlinked")
T.ok(mock.listening["602:1010"] == nil, "and no longer watched"); T.ok(mock.listening["603:1010"], "the study is")
T.eq(mock.vars["AV_ON_ROOMS"], "", "the kitchen's music no longer counts")

-- the Navigator view sees it too
mock.room_av(603, { video = 62 })
local out = S.nav_request("GET", "/api/live", "")
T.ok(out:find('"av:hall"', 1, true) ~= nil, "in the touchscreen view")

-- after a reboot
mock.clock = mock.clock + 60
mock.files["settings.json"] = nil
mock.boot()
_, lv = mock.api("GET", "/api/live")
T.ok(lv.live["av:hall"].on and lv.live["av:hall"].tv, "still on after a reboot")

-- a controller that can't read bindings: icons by what's playing
mock.no_bindings = true
mock.boot()
_, s = mock.api("GET", "/api/state")
T.eq(s.c4rooms[1].kind, nil, "kind not known")
T.ok(s.live["av:hall"].tv, "the TV still lights")
mock.no_bindings = nil
return T.n
