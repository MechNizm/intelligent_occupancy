# Intelligent Occupancy: Driver Spec

> Copied from the Claude Doc [Intelligent Occupancy: Driver Spec](https://claude.ai/artifact/3ZNoF3HL1ZtYQmABoY1h3z) on 2 Dec 2026 (rev 27). The doc is the live copy; copy it here again after changing it.

Nov 26, 2026 · @Luke

## Overview

Intelligent Occupancy is a Control4 DriverWorks driver that learns how a household moves through the home and then lights the way ahead and turns lights off behind them. The installer draws the home on a floorplan, places every light and motion sensor on it, and links each one to its Control4 device. The driver then watches motion and light changes, learns which lights people use in which rooms at which times, and finally runs those lights itself.

The driver has four modes. Each one builds on the one before, so a home can be moved forward only when the learning is good enough.

| Mode | What the driver does | Touches lights? |
| --- | --- | --- |
| Setup | Floorplan and device linking only. Nothing is recorded. | No |
| Record | Logs motion and every light change, and builds the learned model. | No |
| Shadow | Keeps learning and works out what it *would* do, then scores itself against what people actually did. | No |
| Auto | Lights the current room and the predicted next room, and turns lights off in rooms that have gone vacant. Keeps learning from corrections. | Yes |

Creator: MechNizm Creative Studios. Driver name in Composer: **Intelligent Occupancy**. Command prefix in this spec: `IO_`.

## Decisions to confirm

These three choices were made while writing this spec and go beyond the original brief. Each is described in full in its own section; confirm or change them before building starts.

| Decision | What it means | Default | Details in |
| --- | --- | --- | --- |
| Add a Shadow mode | A step between Record and Auto: the driver works out what it would do and scores itself against what people actually did, without touching any lights. Shows the learning is good before Auto is turned on. | Offered once the main rooms reach 80% learning progress | Overview, Learning model, Pages |
| Starting defaults | Web server port **14741**. Command prefix **`IO_`**. Six time-of-day bands (Night 00-05, Early 05-07, Morning 07-12, Afternoon 12-17, Evening 17-22, Late 22-24), each split into weekday and weekend. | As listed | Record mode, Programming surface |
| Safety rules | A person changing a light puts that room on **hold for 30 minutes** (or until vacant). The driver **only turns off lights it turned on itself**, unless a room is set otherwise. It **never turns lights off in a room with motion in the last 60 s**. | As listed | Auto mode |

Also to confirm, from **Adding devices later**: a new sensor can only keep a room occupied until it is trusted (85% agreement over 2 days); a new light waits for 8 samples before Auto switches it on, but goes off with its room straight away.

## Goals and non-goals

Version 1 succeeds when a household in Auto mode rarely touches a light switch, and lights in empty rooms go off without anyone noticing a room going dark on them.

**Goals**

- A floorplan setup page that a dealer can complete for a typical home in under 30 minutes.
- Learning that needs no rules typed in: the driver works out room-to-light links, preferred levels, common routes and vacancy times by itself.
- Path lighting: the next room is lit before the person arrives, at a level suited to the time of day.
- Vacancy shut-off: lights go off once a room is empty, with a warning dim first.
- A person can always override. Any manual change wins, and the driver learns from it.
- Shadow mode reports a prediction score, so the dealer can see the driver is ready before turning on Auto.

**Not in version 1**

- Telling individual people apart. The driver tracks where someone is moving, not who.
- Cameras, phones, presence tags or other position sources. Motion sensors only (door contacts are a possible later addition).
- Shades, HVAC or music following people. The model could feed them later.
- Cloud processing. Everything runs on the controller.

## Floorplan setup page

The setup page is where the driver learns the shape of the home: which rooms exist, which rooms connect, and which lights and sensors sit in each. Without the connections between rooms the driver cannot predict a path, so doorways matter as much as rooms.

**Canvas**

- One tab per floor (Ground, First, Basement, Outside). Stairs are a special doorway that links two floors.
- Optional background image per floor (a photo or PDF export of the real plan) with scale and opacity, so the installer can trace over it.
- Rooms drawn as polygons on a snapping grid (rectangles by drag, L-shapes by clicking corners). Each room has a name, a type (bedroom, bathroom, hall, kitchen, living, outside, other) and a colour.
- Openings drawn on a shared wall: door, open archway or stairs. Openings make the room graph used for prediction.
- Zoom, pan, undo and redo. Touch works for an iPad, but the page is designed for Composer and a laptop browser first.

**Devices**

- A side panel lists every light and motion sensor in the Control4 project, fetched from the driver. Unplaced devices are listed first.
- Drag a device onto the plan to place it. A light belongs to the room it is dropped in; it can be moved to another room or marked as shared between rooms (for example, a landing light).
- A motion sensor gets a coverage circle the installer can resize and rotate as a cone. A sensor can cover part of a room (a zone), a whole room, or more than one room.
- Each device shows its live state on the plan (light level, motion now), so the installer can walk the house and check that the right sensor flashes.
- A device type chooser for lights: dimmer, switch, or colour/tunable. Switches never get a path level, only on or off.
- Extract fans (0.6.0): a light driver, fan relay or fan Experience button chosen on the Devices page (device, type, the variable that says it's running, and its off command) and placed in its room. A room with a fan has a fan dwell time (it stays occupied at least this long after its last motion while the fan runs: someone in the shower) and a fan run-on (Auto mode turns the fan off once the room has been empty this long). A fan is never treated as a light and is never turned on.

**Checks before Record can start**

- Every room with a light has at least one sensor covering it, or is marked as "manual only".
- Every sensor is linked to a real device and has reported at least once.
- The room graph is connected (no island rooms unless marked as such).
- Warnings, not blocks, for rooms with no openings and sensors that cover nothing.

**Saving**: the whole layout is one `floorplan.json` document with a version number. The page saves the full document; the driver keeps the previous copy so an accidental change can be undone.

## Record mode

In Record mode the driver writes down every motion and light event with a timestamp and never sends a command to a light. Two to four weeks of normal living should be enough for the main rooms; rarely used rooms will take longer.

**What is captured**

| Event | Fields | Source |
| --- | --- | --- |
| Motion start | time, sensor, room(s) | sensor variable listener |
| Motion clear | time, sensor, how long it was active | sensor variable listener |
| Light change | time, light, old level, new level, who changed it | light variable listener |
| Mode or setting change | time, what changed | the driver itself |

"Who changed it" is one of: **person** (keypad, app, switch), **driver** (a command this driver sent in the last few seconds), or **other programming** (a scene, timer or other driver). Only person changes count as evidence of what people want. Telling them apart: the driver remembers every command it sends for 5 s, and treats a change that arrives within 2 s of a motion clear on a timer as programming. This needs testing on a real controller; see Open questions.

**Turning events into evidence**

- **Light follows motion**: a person turns a light on within 60 s of motion in a room. This links that light to that room and time.
- **Light without motion**: a light turned on with no nearby motion (from the app, or in a room with no sensor). Logged, but weak evidence.
- **Light off after leaving**: the gap between the last motion in a room and a person turning its lights off. This feeds the vacancy timer.
- **Move**: motion in room B within 30 s of the last motion in an adjacent room A. This is one step on a path.
- **Stay**: how long motion keeps recurring in a room before it moves on.

**Time of day** is kept in six bands by default (Night 00-05, Early 05-07, Morning 07-12, Afternoon 12-17, Evening 17-22, Late 22-24), each split into weekday and weekend. The band edges are editable, and sunrise and sunset can move the Early and Evening edges.

## Learning model

The model is a set of counts, not a neural network, so it runs on the controller's Lua 5.1, updates in constant time per event, and can be explained on screen ("you went from the bedroom to the bathroom 41 of the last 50 weekday mornings"). Four tables make up the whole model, each kept per time band and day type.

| Table | Key | What it holds | Used for |
| --- | --- | --- | --- |
| Moves | previous room, current room, band | counts of the next room | predicting the next room |
| Light use | room, light, band | times turned on after motion, times not, usual level | which lights to turn on, and how bright |
| Stay | room, band | spread of how long people stay | knowing a room is vacant |
| Vacancy | room, band | spread of time from last motion to a person turning lights off | the off timer |

**Prediction.** The next room is predicted from the last two rooms (bedroom then hall predicts bathroom; kitchen then hall predicts living room). If that pair has fewer than 10 samples, the driver falls back to the current room alone, then to the floorplan's openings with equal weight. Rooms that are not connected by an opening are never predicted.

**Confidence.** Each prediction carries a probability and a sample count. Auto mode acts only when both pass their thresholds (defaults: 60% and 10 samples). A light is linked to a room in a band when it was turned on after at least 70% of entries with at least 8 samples.

**Forgetting.** Counts fade by half every 30 days (configurable), so a new routine (school holidays, a new job) takes over in a few weeks. Each night the driver applies the fade and drops entries below a floor, which also keeps the model small.

**Vacancy timer.** A room is vacant when no motion has been seen for its learned timer: the 90th percentile of its stay gaps, clamped between a minimum (default 2 min) and a maximum (default 30 min). Rooms where people sit still (living room, office) learn long timers on their own. A per-room fixed timer can override the learned one.

**Corrections in Auto mode** count more than plain records: turning off a light the driver turned on counts as 3 "not wanted" samples; turning a light back on soon after the driver turned it off lengthens that room's timer by 25% for the band.

**Learning progress** is shown per room and for the whole home: the share of time bands with enough samples. The driver fires an event and offers Shadow mode once the most used rooms reach 80%.

## Auto mode

In Auto mode every motion event lights the room the person is in, lights the room they will probably enter next, and starts the vacancy timer on rooms they have left.

1. **Current room.** Motion in a room turns on its linked lights for this band, at the learned level, unless they are already on. If no light is linked yet, nothing happens (the room is still in Record).
2. **Path ahead.** For the top predicted next room (or the top two, if both pass the threshold), turn its linked lights on at the **Path Level** (default 40% for Evening, 10% for Night and Late, off in daylight bands). Switch-only lights are skipped unless the dealer allows them. Ramp time default 2 s.
3. **Unused path lights.** If no motion reaches a pre-lit room within the **Path Timeout** (default 45 s), its path lights go off again. Once motion arrives, they rise to that room's normal level.

   **Light ahead, room by room** (added in 0.4.0). Each room has a Light ahead slider on its Setup panel, instead of one threshold for the whole home. It sets the chance a room needs of being the next room before it is lit ahead: 1 − 0.9 × slider / 100, so 100 lights it at 10%, 50 at 55%, and 0 never (only once someone is in it). A room left unset uses Prediction Confidence (60%). Up to three rooms can be lit ahead at once. A room lit ahead also goes off as soon as people go another way and it is no longer expected from where they are now, without waiting for the Path Timeout. Shadow mode uses the sliders too.
4. **Vacancy.** When a room's vacancy timer runs out, its lights dim to 50% of their level for a **Warning Time** (default 20 s), then turn off. Motion during the warning restores them and lengthens that room's timer.

**The driver only turns off what it turned on**, unless the dealer turns on "Vacancy applies to all lights" for a room. A light someone turned on by hand is left alone until the room is vacant, and then only if that setting is on.

**Manual override.** A person changing a light the driver controls puts that room on hold for the **Hold Time** (default 30 min, or until the room is vacant). On hold, the driver neither turns its lights on nor off. Turning a light off by hand in an occupied room holds it off until vacancy, so the driver never fights someone who wants the dark. **Manual Off Delay** (added in 0.4.8, default 10 s): after a light is turned off by hand, motion in its room can't turn lights back on for that long; and someone who walks out of a room within 60 s of turning it dark ends that visit, so their next visit lights it again (someone who stays is held dark until vacancy, as before).

**Safety and comfort rules**

- Never turn lights off in a room with motion in the last 60 s, whatever the model says.
- Night mode rooms (bedrooms by default): no automatic "on" at Night or Late, path lights only at Night Level, and no vacancy "off" for lights a person turned on.
- Outside rooms can be limited to after sunset.
- A per-room **Automation** setting: Full, Off only (vacancy shut-off but no auto-on), On only, or None.
- **Pause** for the whole home (for a party or a cleaner), with an optional time limit. Reachable from the dashboard, a command in programming and a Composer action.
- If the model file can't be read at start-up, the driver falls back to Record mode, shows it in a property, and touches no lights.
- Rate limit: at most one command per light per 2 s, so a flickering sensor can't flicker the lights.

## Adding devices later

A home that is already in Auto mode can gain lights and sensors without dropping back to Record. Each new device gets its own learning state, and the rest of the home keeps running on what it has learned. This works because the model is kept by **room**, not by sensor: sensors only tell the driver which rooms are occupied, so a new sensor doesn't throw away the routes already learned.

**Finding them**

- When the driver finds a light or motion sensor that isn't on the plan, it lists it at the top of the Setup page's Devices panel as **New**. It also updates an **Unplaced Devices** property and fires **New Device Found** for programming.
- Once Record has started, an unplaced device is a warning, not a problem, so it never stops the driver running.

**Learning state of each device**

| State | What it means | How it ends |
| --- | --- | --- |
| New | Found, not on the plan yet. Ignored. | Placed on the plan |
| Learning | Placed. Everything it does is recorded, but it doesn't drive automation yet. | Enough samples, or the dealer says Trust now |
| Ready | Treated like every other device. | Moved, replaced or removed |

**A new sensor**

- In a room that already has a sensor, the new one starts by being compared with the existing ones. The Insights page shows how often they agree ("Hall Motion 2 agrees with Hall Motion 94% of the time over 3 days"). It becomes Ready at 85% agreement after 2 days, or when the dealer trusts it by hand.
- **A Learning sensor can keep a room occupied, but can't make it occupied.** Its motion delays the vacancy shut-off, so the worst a faulty new sensor can do is leave a light on longer. It can't turn lights on, or light a path, until it is Ready.
- In a room that had no sensor before (one marked Manual only), the room itself goes into Record while the rest of the home stays in Auto. Moves to and from it start from the floorplan's openings, with equal weight, and fill in as people use it.
- A wider or narrower coverage area changes only which rooms that sensor reports for. The learned routes stay as they are.

**A new light**

- A light added to a room that is already learned starts in Learning. The driver records when people turn it on and how bright, but doesn't switch it in Auto until it has 8 samples in a time band.
- To speed this up, the dealer can choose **Learn like** another light in the same room. The new light then starts with that light's levels and links at a low weight (worth 3 samples), so its own use takes over within days.
- Vacancy shut-off can include a Learning light straight away if the dealer ticks **Turn off with the room**. The default is on, because turning off an empty room is the safe direction.

**A level set by hand** (0.6.3)

- On the Insights Rooms page, a linked light's level can be set for one room and time of day, in place of the learned level. The learned level is shown beside it and keeps being learned from levels people choose; a visit lit at the set level counts as the light being wanted, but not as a level people chose. A level of 0% keeps the light off there at that time (not lit ahead either); those visits aren't counted against it unless someone turns it on. Stored in settings (`levels`), so it is kept through restarts and backups.

**Replacing, moving and removing**

- **Replace** on the plan swaps a failed or upgraded device for a new one in the same spot. The new device takes over the old one's learned data and its Ready state, so a hardware swap costs nothing.
- Moving a light to another room starts its learning again for the new room. Its old room's data is kept in case it moves back.
- A removed device's learned data is kept for 30 days, so putting it back restores it.
- Splitting a room: the dealer chooses which of the new rooms keeps the old room's learning; the other starts in Record. Merging rooms adds their counts together.

**Programming and pages**

- Events (appended): New Device Found, Device Ready.
- Variable `NEW_DEVICES`: how many devices are New or Learning.
- The Live page marks Learning devices with a small badge; Insights lists each one with its samples so far and what it still needs.

## Driver architecture

One main driver does all the work; an optional button driver puts the live view on Navigator. The main driver listens to other drivers' variables and never polls them, so a quiet home costs the controller almost nothing.

*(Diagram: the main driver's data flow, five parts and one feedback loop. See it in the Claude Doc.)*

In Record and Shadow modes the loop stops at the Actor; in Auto it closes, and the driver's own commands are tagged so they never count as a person's choice.

**Files**

| Driver | File | Role |
| --- | --- | --- |
| Intelligent Occupancy | `intelligent-occupancy.c4z` | Floorplan, recorder, model, predictor, light control, pages, web server |
| Intelligent Occupancy Button | `intelligent-occupancy-button.c4z` | uibutton proxy on 5001; opens the live view, icon shows the mode |

**Finding and watching devices**

- Lights and sensors are chosen on the setup page, not in Composer properties. The driver lists candidates from the project (`C4:GetDevicesByC4iName` for light\_v2, motion and contact proxies), and the page shows them by room as Composer names them.
- For each placed device the driver calls `C4:RegisterVariableListener` on its level or state variable. Lights: `LIGHT_LEVEL` (and `LIGHT_STATE` for switches). Motion: the sensor's state variable. Variable ids are looked up by name at start-up, since they differ between proxy types.
- Every 5 minutes, a full re-read of all watched variables catches anything a listener missed (section 6 of the project notes).

**Controlling lights**

- `C4:SendToDevice(proxyId, "RAMP_TO_LEVEL", { LEVEL = n, TIME = ms })` for dimmers; `ON` / `OFF` for switches.
- Each command is recorded for 5 s so its echo is tagged as a driver change, not a person.
- The request record is written **before** `SendToDevice`, because the other driver can reply before the call returns.

**Module layout** (Lua, under `lib/`)

- `floorplan.lua`: rooms, openings, the room graph, device placement.
- `recorder.lua`: event intake, who-changed-it tagging, the event log.
- `model.lua`: the four count tables, fading, confidence.
- `predictor.lua`: next-room and light choice for a motion event.
- `actor.lua`: commands, path timers, vacancy timers, hold and pause.
- Reused from battery-c4: `c4io.lua`, `json.lua`, `pagelink.lua`, `http.lua`, and `web/shared/`.

## Programming surface

Everything the pages can change is also reachable from Composer properties and programming, and per-room items use stable room ids so programming survives renaming and reordering rooms.

**Composer properties**

| Property | Type | Default |
| --- | --- | --- |
| Mode | List: Setup, Record, Shadow, Auto | Setup |
| Automation Paused | List: No, Yes | No |
| Path Level (Evening) / (Night) | Ranged 0-100% | 40% / 10% |
| Path Timeout | Ranged 10-300 s | 45 s |
| Warning Time | Ranged 0-120 s | 20 s |
| Hold Time | Ranged 5-240 min | 30 min |
| Vacancy Minimum / Maximum | Ranged minutes | 2 / 30 |
| Prediction Confidence | Ranged 40-95% | 60% |
| Learning Fade (half-life) | Ranged 7-120 days | 30 days |
| Allow Control From Dashboard | List: No, Yes | No |
| Dashboard PIN | String (password) | empty |
| Web Server Port | Integer | 14741 |
| Learning Progress | Read-only |  |
| Prediction Score (last 7 days) | Read-only |  |
| Settings Saved | Read-only |  |
| Driver Version | Read-only |  |
| Debug Logging | List: Off, On | Off |

**Variables**: `MODE`, `PAUSED`, `OCCUPIED_ROOMS` (comma list of names), `LAST_ROOM`, `PREDICTED_ROOM`, `HOME_OCCUPIED` (bool), `LEARNING_PROGRESS` (%), `PREDICTION_SCORE` (%), plus one bool `<Room> Occupied` per room, added and removed with stable ids.

**Events** (appended, never reordered): Mode Changed, Automation Paused, Automation Resumed, Home Occupied, Home Vacant, Learning Ready, Override Detected, New Device Found, Device Ready, then dynamic per-room events `<Room> Occupied` and `<Room> Vacant`. Dynamic event ids are persisted, and only events for deleted rooms are deleted.

**Conditionals**: Mode is (LIST), Automation is paused (BOOL), Room is occupied (LIST of rooms), Home is occupied (BOOL), Learning progress (NUMBER).

**Commands** (with matching Composer Actions): Set Mode, Pause Automation (minutes, 0 = until resumed), Resume Automation, Hold Room (room, minutes), Release Room, Forget Room Learning (room), Forget All Learning (asks to confirm), Back Up, Restore.

## Pages

Three React pages share one floorplan renderer, so what the installer draws is exactly what the homeowner later sees lit up. All pages are dark by default with a light/dark toggle, use `system-ui, -apple-system, "Segoe UI", sans-serif`, and are bundled with esbuild into one HTML file each in `www/`.

| Page | Where it opens | Who uses it | What it shows |
| --- | --- | --- | --- |
| Setup (`setup.html`) | Composer tab, laptop browser | Dealer | Floorplan editor, device panel, checks, settings sidebar, backup and restore |
| Live (`live.html`) | Navigator button, Composer tab | Homeowner, dealer | Floorplan with motion pulses, lights glowing at their level, occupied rooms shaded, the predicted next room outlined, mode and pause pills, hold timers |
| Insights (`insights.html`) | Composer tab, Live page tab | Dealer, curious homeowner | Learning progress per room, common routes per time band, learned light links with confidence, vacancy timers, Shadow mode score, a recent events list |
| Feedback (`feedback.html`) | Composer tab, the Intelligent Occupancy Feedback button | Homeowner, dealer | Auto mode's last 120 actions to score (right, too early, too late, wrong room, not needed, too bright, too dim...), with notes, the driver's own guesses, misses reported by hand, and a 7-day summary with what to try (0.5.0) |
| Floorplan (`floorplan.html`) | Composer tab | Dealer | The Floorplan button's locked plan (`setup.html?view=plan`), with switching allowed, for testing (0.5.0) |

**Insights in detail**

- Learned rules in plain words: "Weekday mornings: Bedroom then Hall leads to Bathroom (82%, 47 times)". Each rule can be **locked** (never fades) or **removed**.
- A room-by-band grid of vacancy timers, with the learned value and any fixed override.
- Shadow mode report: of the last N moves, how many the driver predicted correctly, how many lights it would have turned on that a person then turned on, and how many it would have turned off too early.

**How pages reach the driver** (as in the project notes, section 3)

- Composer tabs use the REST API path: `IO_API` command, reply pieces in variables `IO_REPLY_1` to `_8`, 6000-character pieces.
- Navigator (touchscreens and the app, also away from home) uses the bridge: the button driver receives `IO_API` on 5001, relays it to the main driver, and returns `IO_API_REPLY` pieces through `SendDataToUI`.
- A plain browser on the LAN uses the driver's own HTTP server on port 14741 as a fallback.
- The Live page polls only while visible, every 2 s by default, and the driver answers `{same:true}` when nothing has changed. Motion and light changes bump a state key, so most polls cost almost nothing.
- Control from the Live page (pause, hold a room, change mode) needs "Allow Control From Dashboard" and, if set, the PIN.

**Layout sizes**: Live must fit a T-series landscape web view (960×528 CSS px) with no scrolling, with the tab bar in a left sidebar; portrait phone layout uses a two-row header. The floorplan scales to fit and floors switch with tabs.

## Storage, controller load and testing

Weeks of learning are the driver's most valuable state, so the model is saved in two places and is never overwritten by an empty one.

**Where everything lives**

| Data | Stored in | Written | Lost copy | Unreadable copy |
| --- | --- | --- | --- | --- |
| Settings | persist + `settings.json`, each with `saved_at` | on every change | use the other copy | run on defaults, flag it, don't overwrite |
| Floorplan | `floorplan.json` + `floorplan.prev.json` | on save from Setup | use the previous copy | flag it, stay in Setup |
| Model | `model.json` + persist summary | every 10 min if changed, and before a mode change | use the other copy | fall back to Record, keep the file, flag it |
| Event log | `events-YYYY-MM-DD.jsonl`, 30 days kept | buffered, flushed each minute | that day only | skip the file |
| Dynamic event and variable ids | persist | when rooms change | rebuild from floorplan, same ids | same |

Back up and restore covers settings, floorplan, model and event logs, and keeps the site's own port and PIN on restore. The event log can also replay into a fresh model ("Relearn from history") after a change to how evidence is counted.

**Controller load**

- Listeners only, no polling of lights or sensors; a full re-read every 5 minutes.
- Each event updates the model in constant time; prediction runs only on a motion start.
- Read-only properties (Learning Progress, Prediction Score) update at most once a minute. Per-room occupied events are held for the room's warning time so a sensor flicker doesn't fire them over and over.
- Pages served gzipped with an ETag; Live polls only while visible and backs off up to 10× when the driver is unreachable.

**Testing**

- Lua tests run in Node through fengari against `tests/c4mock.lua`, with mock light and motion drivers that echo commands like the real ones.
- A **household simulator** (`tests/sim_household.js`) plays scripted routines, such as a weekday morning (bedroom, bathroom, hall, kitchen) and an evening (living room, kitchen, stairs, bedroom), with random variation. Tests check that Shadow mode reaches a set score after N simulated days, by calling the scheduled functions with future times rather than advancing the clock.
- Tests for each storage case above: reboot, lost copy, unreadable copy.
- Tests for the safety rules: no off with recent motion, manual hold, night rooms, rate limit.
- Playwright screenshots of Live at 960×528 and phone portrait, and of Setup at laptop size, against `tests/sim_server.js`.

## Phased plan and open questions

Build in five phases, each ending in a test on a real controller, and turn on light control only after Shadow mode has proved the predictions.

1. **Foundation and Setup page.** Packaging, settings storage, device discovery, floorplan editor, live device states on the plan. *Gate: a whole home drawn and every device flashing in the right room.*
2. **Record and Insights.** Listeners, who-changed-it tagging, event log, model tables kept by room, a learning state for each device, Insights page. *Gate: two weeks recorded at a test home with sensible learned links.*
3. **Shadow mode.** Predictor and scoring, the Shadow report. *Gate: next-room prediction right at least 70% of the time in the main rooms, with no more than 0.5 rooms predicted for nobody per prediction (from 0.4.7). The report also scores the same moves at other confidence levels (what if), so a level can be chosen from the home's own data.*
4. **Auto mode in steps.** Vacancy shut-off first, then current-room on, then path lighting. New devices join while the rest of the home stays in Auto (Learning sensors can only keep a room occupied; Replace and Learn like). Hold, pause and safety rules from the start. Button driver and Live page on Navigator. *Gate: a week in Auto with the household reporting no annoyances.*
5. **Refinements.** Sunrise and sunset bands, door contacts, relearn from history, more light types.

**Build status.** Phases 1 to 3 are built as version 0.3.0 (27 Nov 2026), and phase 4 (Auto mode) as 0.4.0 and 0.4.1 (2 Dec 2026), all waiting for their gate tests on a controller. Phase 1 also gained building the plan from a picture (Set the scale, Find rooms, Split room). It differs from this spec in these places:

- Devices come from the project *and* from two Composer properties, **Lights** and **Motion Sensors**. The properties are a fallback in case the project lookup misses a device.
- The main driver's own Navigator button already opens the plan read-only, with lights and sensors live, ready for the walk test on a touchscreen.

* The Mode property offers only Setup and Record for now; Shadow and Auto are added to the list in their phases.
* A sensor that covers two rooms counts motion for whichever of them the person is already in, or the one next to the last room.
* The events Automation Paused, Automation Resumed and Override Detected are already declared (so ids never move), but only fire from phase 4.

- Shadow mode keeps a prediction while the person stays in the room, and drops it when that room goes empty, rather than after a fixed time.
- Early mornings use the night path level; the morning and afternoon bands get no path light.
- Light time saved counts from the would-be off until someone comes back or turns the light off.

* Added in 0.3.1: Advanced Lighting scenes. Each scene belongs to a room and is learned like a light; Auto mode can run a room's scene instead of its single lights. Scenes are found by listening to the Advanced Lighting agent's events, imported from a list, or added by hand, and run with ACTIVATE\_SCENE / DEACTIVATE\_SCENE.

Phase 4 as built in 0.4.0 and 0.4.1:

- Auto is a fourth mode. Shadow keeps running alongside it, so the Shadow report goes on scoring, with two Auto tiles: rooms lit ahead and walked into, and lights switched.
- All three steps (vacancy off, current-room on, path lighting) came in one version, not one after another. Each room's Automation setting (Full, Off only, On only, None) and the Light ahead slider at 0 can still bring a home in step by step.
- Built as this spec says: Path Timeout 45 s, ramp 2 s, no path light in daylight bands (a Path Level (Day) property, 0 by default), switches skipped as path lights unless Path Lights on Switches is Yes, and the vacancy warning (half level for 20 s; motion during it lengthens the room's timer, once more for each return, until it goes off cleanly).
- Also as specified: off only what the driver turned on (or every light with Vacancy applies to all lights), the hold, pause, the 60 s guard, night mode rooms, outside rooms after dark, the 2 s rate limit and the unreadable-model fallback.
- Hold: a person's change holds every room the light is in. A change to a light in an empty room (from the app) holds it for the Hold Time. A scene's or programming's change is no hold.
- Pause works from the Insights tab, Composer actions and programming (Pause Automation with Minutes, Resume Automation, Toggle Pause). It survives a restart. Not yet from a touchscreen.
- After dark uses sunrise and sunset worked out from the Latitude and Longitude properties. Without them, the evening, late, night and early bands count as dark.
- With an unreadable model, Auto stays the mode but only records and touches no lights, until Relearn from history or Forget all learning replaces the model.
- A light the driver turned on that people leave on counts as wanted at that level. One a person turns off within 2 minutes counts as not wanted, so links don't fade just because people stop touching the switch.
- Still to do in phase 4: new devices joining while the home stays in Auto (Learning sensors, Replace, Learn like), and the button driver and Live page.

**Open questions**

- [ ] Which motion sensors must be supported first (Control4 wireless, Lutron, Z-Wave via a third-party driver, contact sensors acting as motion)? Their variable names differ.
- [ ] Do the sensors report "clear" quickly, or hold motion for minutes? A long hold weakens path timing.
- [ ] Can a person change be told apart from a scene or timer reliably? This needs a test of what the light\_v2 proxy reports for each source.
- [ ] Should the driver control lights directly, or through Control4 Advanced Lighting scenes where they exist?
- [ ] How to handle two people moving in different parts of the home at once: track several "paths" or treat rooms independently?
- [ ] Pets: offer a per-sensor "ignore short motion" setting, or rely on pet-immune sensors?
- [ ] How should the driver behave with existing programming that already turns lights on with motion: warn, or take over?
- [ ] Is 14741 free on your sites for the web server port?
- [ ] Is a separate button driver wanted, or is a Composer tab plus the main driver's own button enough?
