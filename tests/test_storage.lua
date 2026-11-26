-- Settings and floorplan storage (CLAUDE.md 5 and 10): a reboot, a lost copy, an unreadable copy, for each
local T = require("t")
local X = require("fixtures")
local mock = require("c4mock")
local J = require("lib.json")

X.project(mock)
mock.boot()
T.eq(mock.props_updated["Floorplan Saved"], "Not saved yet", "fresh install")
T.eq(mock.props_updated["Settings Saved"], "Not saved yet", "fresh install settings")
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), base_rev = 0 })
mock.api("PUT", "/api/settings", { debug = "Info" })
T.eq(Properties["Debug Level"], "Info", "settings page sets the Composer property")

local function rooms() local _, s = mock.api("GET", "/api/state"); return #s.floorplan.rooms, s end

-- reboot
mock.clock = mock.clock + 60
mock.boot()
T.eq((rooms()), 4, "floorplan back after a reboot")
local _, s = mock.api("GET", "/api/state")
T.eq(s.settings.debug, "Info", "settings back after a reboot")
T.eq(#s.issues, 0, "no storage problems")

-- lost file copy: the project's copy is used
local file_fp, file_set = mock.files["floorplan.json"], mock.files["settings.json"]
mock.files["floorplan.json"], mock.files["settings.json"] = nil, nil
mock.boot()
T.eq((rooms()), 4, "floorplan from the project copy")
T.ok(mock.log[#mock.log] and true, "")
-- lost project copy: the file is used
mock.files["floorplan.json"], mock.files["settings.json"] = file_fp, file_set
mock.persist["floorplan"], mock.persist["settings"] = nil, nil
mock.boot()
T.eq((rooms()), 4, "floorplan from the file copy")
local _, s2 = mock.api("GET", "/api/state")
T.eq(s2.settings.debug, "Info", "settings from the file copy")

-- the newer copy wins
local plan = X.plan(); plan.rooms[1].name = "Entry"
mock.clock = mock.clock + 60
mock.api("PUT", "/api/floorplan", { floorplan = plan, force = true })
local new_file = mock.files["floorplan.json"]
mock.clock = mock.clock + 60
plan.rooms[1].name = "Foyer"
mock.api("PUT", "/api/floorplan", { floorplan = plan, force = true })
mock.files["floorplan.json"] = new_file          -- the file write of the last save was lost
mock.boot()
local _, s3 = mock.api("GET", "/api/state")
T.eq(s3.floorplan.rooms[1].name, "Foyer", "newer project copy wins over an older file")

-- both copies unreadable: empty plan, nothing overwritten until the user saves
mock.persist["floorplan"] = "{broken"
mock.files["floorplan.json"] = "{also broken"
mock.persist["settings"] = "{broken"
mock.files["settings.json"] = "nope"
mock.boot()
local n, s4 = rooms()
T.eq(n, 0, "empty plan for now")
T.eq(#s4.issues, 2, "both problems reported to the page")
T.ok(mock.props_updated["Floorplan Saved"]:find("Couldn't read", 1, true), "Floorplan Saved says so")
T.ok(mock.props_updated["Settings Saved"]:find("Couldn't read", 1, true), "Settings Saved says so")
mock.api("PUT", "/api/prefs", { theme = "dark" })      -- a small change doesn't overwrite unreadable settings
T.eq(mock.persist["settings"], "{broken", "unreadable settings left alone")
T.eq(mock.files["floorplan.json"], "{also broken", "unreadable floorplan left alone")
-- restoring from a reboot still finds them broken (nothing was overwritten)
mock.boot()
T.eq((rooms()), 0, "still unreadable after another reboot")
-- the user saves: both replaced
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), force = true })
mock.api("PUT", "/api/settings", { debug = "Error" })
mock.boot()
local n5, s5 = rooms()
T.eq(n5, 4, "saved plan after the user saved")
T.eq(#s5.issues, 0, "problems gone")

-- an unreadable copy beside a good one: the good one is used
mock.files["floorplan.json"] = "garbage"
mock.boot()
T.eq((rooms()), 4, "good project copy used when the file is garbage")

-- the controller can't write files: the project copy still saves, and the property says so
mock.files_broken = true
mock.api("PUT", "/api/floorplan", { floorplan = X.plan(), force = true })
T.ok(mock.props_updated["Floorplan Saved"]:find("file write failed", 1, true), "file write failure shown")
mock.files_broken = nil

-- Composer's Debug Level wins over the saved setting
Properties["Debug Level"] = "Debug"
mock.boot()
local _, s6 = mock.api("GET", "/api/state")
T.eq(s6.settings.debug, "Debug", "property wins")

return T.n
