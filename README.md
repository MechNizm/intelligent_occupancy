# Intelligent Occupancy (Control4 driver)

Copyright 2026 MechNizm Creative Studios.

A Control4 DriverWorks driver that learns how a household moves through the home, then lights the way ahead and turns lights off in empty rooms. The spec is the Claude Doc "Intelligent Occupancy: Driver Spec", with a copy in `docs/spec.md`.

It started from the battery-c4 template (`lib/c4io.lua`, `lib/json.lua`, `lib/pagelink.lua`, `lib/http.lua` and `web/shared/`), with the command prefix changed to `IO_`. `CLAUDE.md` holds the Control4 driver notes from that project.

## Turned dark by hand: the lights come back at the next motion (0.6.20)

- Turning every light in an occupied room off by hand used to keep that room dark until it emptied, so someone coming back before then got no lights. Now the room counts as empty straight away (no hold), and the next motion there after the **Manual Off Delay** (10 s) turns its lights on again.
- Each room's Setup panel has a new **Turned dark by hand** setting: **Lights back on at the next motion**, or **Stay dark until empty** (as before). Bedrooms stay dark unless set, so turning the lights off to sleep and then moving in bed doesn't turn them back on.
- Turning off only some of a room's lights still holds it until it's empty. A Manual Off Delay of 0 keeps the old behaviour everywhere.
- For a minute after a room is turned dark, motion seen only by a sensor it shares with the room next door (someone walking out) doesn't bring it back.
- The Shadow report's latest decisions show it as **turned dark**.

## Rooms page: a glass header (0.6.19)

- The Rooms page's header (title, Time of day and the column headings) is now frosted glass like the other panels, instead of a solid dark band. The column headings are drawn in it, lined up over the table's columns, so the whole header is one panel. On touchscreens and in the app, where the pages draw no blur, it stays solid so the rooms scrolling under it don't show through.

## Rooms page: arrows and a header that stays put (0.6.18)

- **Time of day** has ‹ and › buttons either side of the list, to step to the previous or next time of day (round from the last to the first). The Routes page has them too.
- On the Rooms page, the title, its note and **Time of day** stay at the top while the rooms scroll under them, with the table's column headings just below.
- The note under the title uses the page's full width: one line where it fits, two where it doesn't.

## Sensors that cover more than one room (0.6.17)

- Motion on a sensor that covers several rooms now counts in every room it covers. Before, it counted in only one of them (the room someone was already in, or the first one ticked), so a room it shared, like a kitchen seen by the hall or living room sensor, wasn't turned on or kept on.
- Moves are still learned from the one room it chooses. A room that counted as occupied only through a shared sensor, with nobody switching a light there and no motion of its own, isn't learned from.
- To keep a room's lights off when only the next room is in use, untick it on the sensor's panel.

## Rooms page tidied (0.6.16)

- The Insights Rooms page has one row per light, with its own columns: **Light**, **Turned on** (how often people turned it on there), **Learned** (the learned level, as a tag) and **Level used** (the picker). The room's name, visits, **Counts as empty after** and **Dwell time** span its lights, so every column lines up.
- The **Learned** tag stays when you choose your own level (shown dimmed), so you can see which lights have a learned level to go back to.
- Lights are in the same order (by name) at every time of day.
- **Forget…** for a room is now a small link under its name.

## Every light listed on the Rooms page (0.6.15)

- The Insights Rooms page now lists every light and scene placed in a room on the plan, not only the ones people have turned on there. A light with nothing learned yet reads **not yet**, and its level can be set by hand straight away (which links it there, as in 0.6.13). A room with no lights on the plan says so.

## Dropdown lists easier to read (0.6.14)

- The open list of a dropdown (such as **Time of day**) was drawn light grey with light text in Composer's tab browser, which ignores the page's dark theme there. Its options now have solid colours of their own on every page: dark with light text in the dark theme, white with dark text in the light theme.

## A level set links the light (0.6.13)

- Choosing **Set: N%** (above 0%) for a light on the Insights Rooms page now also links it there at that time of day, so Auto turns it on at that level as people come in (and lights the way with it at the path level), without waiting for it to be learned. Its chip reads **linked (set)** until it is linked by learning too. Choosing Learned again goes back to learning it.
- A level set for a time of day where the light has nothing learned yet (for example with **All times**) still shows, and is used, for that time of day, while the light is on the plan.
- The learning report shows `linked` (learned or set) and `learned` for each link. When a room stays dark because nothing is linked, the Lua log now says a light can also be linked by setting its level.

## All times at once (0.6.12)

- Insights tab, **Rooms** page: an **All times** button beside each picker (a light's level, **Counts as empty after** and **Dwell time**) uses the choice shown for the time of day you're looking at at every time of day, after asking. It replaces what's chosen at the other times of day; a Learned or Setup choice puts every time of day back to that.
- The API takes `all: true` on `PUT /api/levels` and `PUT /api/room-times`.

## Room times by time of day (0.6.11)

- Insights tab, **Rooms** page: **Counts as empty after** is now a picker, like a light's level. It reads **Learned: N min** (or **Default: N min** until it has learned) until you choose **Set: N min** (1 minute to 4 hours) for that room at that time of day. Choose the first entry to go back to learned.
- A new **Dwell time** column shows the room's dwell time (the shortest time it stays occupied after its last motion). It reads **Setup: N min** (or **Setup: none**), from the room's Setup panel, until you choose **Set: N min** or **Set: none** for that time of day. The longer of the two times applies; when the dwell is the longer one, the empty-after cell says so.
- Used live, in Shadow and Auto, and by Relearn from history. Kept with the other settings (persist and settings.json, and in backups). The learning report shows them as `timers_set` and `dwells_set` per room. The API is `PUT /api/room-times {room, band, what: "empty" | "dwell", minutes}` (no minutes: back to learned, or the Setup panel's dwell).

## Solid dialog boxes (0.6.10)

- Confirmations and other dialog boxes (such as **Turn off** a room's TV and speakers on the Floorplan button's page) were nearly transparent on touchscreens, where the frosted blur isn't drawn. They now have a nearly solid background (94% in the dark theme, 95% in the light), on every page.

## Room names on top (0.6.9)

- Room names (with their pill, or dot and caption) are drawn last, over the lights' glow, the sensors' ranges, the devices and the TV and speaker tiles, so a lit light never washes them out.

## Room names: the pill and the dot fit the name (0.6.8)

- Each room's name is measured once drawn, so the pill fits it exactly with the name centred (it was sized from the number of letters, so short names like WIR had too much room and long ones too little), and in Dot and caption the dot is always the same gap before the name. Names in the middle of a room are centred as a whole (dot and name, or the pill); **manual only** sits under the pill, or under the caption.
- The pill of an active room is now a translucent darkening of the plan behind it (a light wash in the light theme), and the red and amber pills are slightly see-through.

## The Show list keeps its rooms (0.6.7)

- The Control button's **Show** list (and the Floorplan button's **Start Floor** list) lost its rooms and showed only "Whole home": Composer puts back the list from driver.xml when the project is reloaded, and the button filled it only when the main driver's rooms changed. Now it fills them again at every answer from the main driver (start-up, every 10 minutes, any property change, **Register with the main driver again**) and every 2 minutes. If the list is empty when you open Composer, wait up to 2 minutes or run that action, then open the list again.

## Room control on the room's name (0.6.6)

- The round badge in each room's corner is gone: automatic control now shows on the room's name. The arrow beside **Control** (Setup tab toolbar, and View on the Floorplan button's page) chooses **Name in a pill** (green outline when active, filled red when disabled, amber when the whole home is off) or **Dot and caption** (a coloured dot before the name, "Auto on", "Auto off" or "Home off" under it). Rooms that are off are still hatched. With room names hidden, a coloured dot shows it.
- On touchscreens, tapping the room's name (unlocked) turns its control on or off, as the badge did. Kept per button with the other View choices (`show.control`: `pill`, `caption` or false). A control badge moved by hand (`room.marks.ctl`) is no longer used.
- The show / hide menus now open over the side panel.

## Set: 0% keeps a light off (0.6.5)

- The level picker on the Insights Rooms page now has **Set: 0% (stays off)**: Auto mode doesn't turn that light on in that room at that time of day, nor light the way with it. Other lights in the room work as before. If that leaves the room with nothing to turn on, its **stayed dark** entry says the linked lights are set to 0%.
- Visits while it's kept off don't count against the light (unless someone turns it on by hand, which still counts), so its link and learned level are kept for when you choose Learned again.

## Hours beside the time of day (0.6.4)

- On the Insights Rooms and Routes pages, the hours of the chosen time of day show beside its picker ("Monday to Friday, 12:00 to 17:00"), from the band start hours in Learning settings.

## Set a light's level by time of day (0.6.3)

- Insights tab, **Rooms** page: each linked light now has a level picker for the time of day shown. It reads **Learned: N%** (the level Auto uses now, learned from how people set it) until you choose **Set: N%** (10 to 100%). Auto then turns that light on at the set level in that room at that time of day, and lights the way ahead at no more than it. Choose Learned again to go back.
- The set level is used while the light is linked (turned on in enough visits; from 0.6.13 a level set links it). It doesn't change what is learned: visits where the driver used a set level still count as the light being wanted, but not as people wanting that level, so the learned level stays beside it. A level changed by hand during a visit is still learned.
- Kept with the other settings (persist and settings.json, and in backups). The learning report shows it as `set` in each room's links. The API is `PUT /api/levels {room, light, band, level}` (no level: back to learned).

## Stayed on, and both in the event list (0.6.2)

- When a room empties in Auto mode and lights in it are left on, the driver now says why, in the Lua log (Info) and as **stayed on**: Turn Off Empty Rooms is off, automation paused, automatic control off for the room, its Automation On only or None, motion in the last 60 s, or light by light: it also lights a room someone is in, it wasn't turned on by this driver (and Vacancy applies to all lights isn't ticked), or a person turned it on in a night mode room. Also when a warning ends and the lights can't go off.
- **Stayed on** and **stayed dark** now also show, with their reasons, in the Insights tab's event list (Latest), among the motion and light events, as well as in the Shadow report's latest decisions. They're shown there only, never written to the event log files, so relearning is unchanged.

## Fans under the Lights button (0.6.1)

- Extract fans are shown and hidden with the lights (their names follow the Lights arrow's choice). Placing a fan now shows the lights again if they were hidden, so it doesn't vanish when it's dropped, and hiding the lights (not the sensors) lets go of a selected fan.

## Extract fans (0.6.0)

- A new device type for the floorplan: an extract fan on a light driver, a fan relay or a fan Experience button. Chosen on the Devices page (**Add an extract fan**: the device, its type, the variable that says it's running, and the command that turns it off), then placed in its room on the plan, where it turns while it runs. A light chosen as a fan is a fan only: never learned from, lit ahead or turned on.
- **Dwell time while the fan runs** (room panel): while the fan runs, the room stays occupied at least this long after its last motion, so someone in the shower isn't left in the dark.
- **Fan run-on** (room panel): in Auto mode, a fan left running in an empty room is turned off after this long (not while paused, with the room's control off, or its Automation On only or None). Shown as **fan off** in the Shadow report; the learning report lists each fan and each room's fan settings.
- SDK CHECK: the relay proxy's OPEN command, and Experience button fan drivers' commands and variables, need confirming on a controller.

## Stayed dark in a room that was already occupied (0.5.5)

- Lights are switched on only at the start of a visit (a room going from empty to occupied). Motion in a room that already counts as occupied isn't a new visit, so 0.5.4 said nothing about it. Now, once a visit, the first motion in an occupied room whose lights are all off gets a **stayed dark** entry (and a Lua log line) saying since when it has counted as occupied, and what would stop its lights coming on now: a hold, the room's settings, nothing linked yet, or no lights on the floorplan for it.

## Stayed dark on the Insights page (0.5.4)

- The same reasons now show on the Insights page's Shadow report, in its recent list, as **stayed dark** entries ("Into Hall: stayed dark, no light is linked to it for Weekend evening yet (...)"), so they can be checked from a touchscreen without Composer or a debug level. Not when the room's linked lights were already on. They aren't Feedback items, and they aren't written to the event log, so relearning is unchanged.

## Why a room stayed dark (0.5.3)

- When someone comes into a room in Auto mode and no light is turned on, the Lua log now says why (Debug Level Info): paused, automatic control off for the room, on hold after a change by hand, the Manual Off Delay, the room's Automation setting, after dark only, night mode, its linked lights already on, or nothing linked yet. For nothing linked, it lists each light learned there at that time of day, with the share of visits it was turned on in, and says which are programmed (never switched by this driver).
- The learning report adds each room's Auto settings (`auto`) and its learned lights in every time band (`links`: share of visits turned on, visits, level, linked, programmed).

## Merge with main (0.5.2)

- Brings in main's What-if scoring (0.4.7) and Manual Off Delay (0.4.8). The button and feedback work from 0.4.7 to 0.5.1 was built alongside them, so two version numbers appear twice below; 0.5.2 has both.

## No frosting on touchscreens (0.5.1)

- Touchscreen web views drew the frosted panels' `backdrop-filter` blur with coloured streaks. Pages opened anywhere but a Composer tab (no `apitoken` on the address) now get `html[data-noblur]`: every backdrop blur off, and the glass panels a more solid tint (`glass.css`). `?blur=1` turns the blur back on for a test.

## Feedback on Auto mode; Floorplan tab (0.5.0)

- New **Feedback** tab and companion driver **Intelligent Occupancy Feedback** (`dist/intelligent_occupancy_feedback.c4z`, the button driver.lua as `VIEW_KIND = "feedback"`): Auto mode's recent actions to score, with notes, the driver's own guesses (`hint`), misses reported by hand, and a 7-day summary with advice where the same problem repeats in a room.
- `lib/feedback.lua` keeps the last 120 actions (only in Auto mode), saved as `feedback` (persist + feedback.json): new actions at most once a minute, scores straight away; an unreadable copy isn't saved over until something is scored. In the backup.
- API: `GET /api/feedback` (`?key=` for `{same:true}`), `PUT /api/feedback { id, score, note }`, `POST /api/feedback/missed { room, what, note }`. Touchscreens score unless **Touchscreen Feedback** is Not allowed. New read-only property **Feedback**.
- The Feedback button's icon: `feedback`, `feedback_new` (a red dot: something from the last day to score), `offline`.
- New **Floorplan** tab: `floorplan.html` opens `setup.html?view=plan` with Composer's address details; from Composer the plan may switch lights, rooms off and room control.
- `FEEDBACK=1 node tests/sim_server.js` starts the simulator in Auto mode with a sample list (`/feedback.html`, `?view=feedback` as the button).

## Composer icons on the glass tile (0.4.9)

- All three drivers' Composer icons (16 px in the project tree, 32 px in the driver list) are now on the Navigator icons' dark glass tile: the house with its lamp, the Glass switch (on), and the floorplan with its lamp. The 16 px ones are simpler drawings with thicker lines.
- The Control button's icons: the switch's see-through track no longer lets the background show through (in Navigator's light theme it did), and the Glass switch's dimmed roof (off) has no darker dots at its ends.

## Ring icon as the mock-up (0.4.8, button branch)

- The Control button's **Ring** style keeps the mock-up's blue-to-amber ring; only the dot in the middle is green when on.

## Control button: new icons, Icon Style, keypad connections (0.4.7, button branch)

- New Control button icons in the pages' dark glass look, green when on. **Icon Style** picks **Glass switch** (a roof over a switch) or **Ring** (a ring round a house with a dot in the middle). Ring pictures are the same display-icon states with `ring_` in front.
- The Control button has keypad connections **Enable / Disable / Toggle automatic control** (Button Link, 300 to 302) for its room or the whole home. A press goes to the main driver as `IO_CONTROL_KEYPAD { ROOM, KIND }`. The LEDs follow the main driver's LED colours, which now come with the button's state (`IO_VIEW_INFO` / `IO_VIEW_STATE` carry `WHY` and `LEDS`).

## Manual Off Delay (0.4.8)

- New setting **Manual Off Delay (s)** (Composer property; Insights, Learning settings: **Stay off after turned off by hand**; `settings.auto.quiet_s`, 0-120, default 10). Auto mode only.
- When a light is turned off, not by this driver, nothing turns its rooms' lights back on for that long: not a visit, not light ahead, not motion during a warning (`AU.light_off`, `AU.quiet`). It starts as the light changes (`S.heard`), not when the change is tagged 2-3 s later, so motion in between can't slip through. An off just after the driver's own dim counts as a person's.
- When someone walks out of a room within 60 s of turning it dark (every light in it off; `A.WALK_OUT_S`), that visit ends there (`TR.vacate`): the dark hold ends, and motion there until the delay is over (at least 10 s after the move, `TR.EXIT_SETTLE`) is them on the way out and is ignored. Their next visit is a new one, with the lights on as usual. Shown as **left dark** in the Shadow report's list; not scored as a vacancy.
- Someone who turns the lights off and stays (no move out) is held dark until the room is empty, as before. 0 turns all of this off.

## What-if scoring, and a fairer gate for Auto (0.4.7)

- Shadow report, new **What if it were more or less sure** table: at each move Shadow mode also predicts at 80, 60, 50, 40, 30 and 20% (`SH.LEVELS`), as if Prediction Confidence were that level for every room (Light ahead sliders left out), and scores those predictions the same way (`w` in the day stats and each room's stats). Each row shows the share of moves predicted, the share right, rooms predicted for nobody per prediction, the main rooms, and whether that level would pass the gate. **Use** sets Prediction Confidence to that level. Nothing else reads the what-if predictions, so they switch nothing in Auto mode.
- The gate for Auto (`SH.gate`) also counts **rooms predicted for nobody** (`unused`: a prediction of two rooms with one right is 1). Each main room now needs 70% right (`SH.GATE_RIGHT`) **and** 0.5 or fewer rooms for nobody per prediction (`SH.GATE_UNUSED`), over 20+ predictions (`SH.GATE_PRED`). So lighting more rooms can't get Auto past the gate on its own. The By room table has a **For nobody** column. Days scored before 0.4.7 have no unused count, so they are judged on right only.
- **Prediction Confidence** goes down to 10% (was 40%), so a level from the what-if table can be used.

## Full build of every branch (0.4.6)

- No new features: a fresh build of the three drivers with everything from 0.4.2 to 0.4.5 (all branches merged into main), under a new version so Composer updates cleanly over any 0.4.2 already installed.

## Shadow scores rooms with control off too (0.4.5)

- Shadow mode (on its own, or running alongside Auto) now scores rooms whose automatic control is off, for the whole home or the room, as it does every other room: predictions into them, path lights, lights on at a visit, offs when they empty. So the report keeps showing how well those rooms are learned while the driver leaves them alone.
- Its decisions there are marked **(control off: not done)** in the Shadow report's list (`ctl_off`). Auto mode still never touches those rooms (`may_on` / `may_off` read `ctx.held`).

## Visits under the progress bars (0.4.4)

- Insights, Overview, Learning progress: under each room's bar, its visits and the time of day closest to being known ("42 visits · next: Weekday evening, 8.7 of 10"), from the rooms' per-band visits already in `/api/insights`. A time of day is known for a room at 10 visits (`MD.SAMPLES`).

## Learning report in the Lua Output (0.4.3)

- Composer's tab browser blocks both Download a backup and the clipboard. New Composer action **Write the learning report to the Lua log** (`LEARNING_REPORT`, `S.report()`): one line of JSON per room (its sensors, Watched through, dwell, control, visits and progress, visits by time band), per sensor and contact (rooms covered, learning state, hold, motions in the last 7 days, state now), per light, the devices found but not placed, and the log's size. Printed between two marker lines, to copy from Composer's Lua Output.

## Copy backup to the clipboard (0.4.2)

- Setup tab, Backup: **Copy backup to the clipboard**, for when Composer's tab won't download a file. The floor pictures are left out unless **With the floor pictures** is ticked (`pictures_left_out` in the copy). If the browser refuses the clipboard, a box shows the text to copy by hand. Restore from a file takes the pasted copy back (saved as .json).

## Auto mode as the spec has it: holds, pause, the warning, room rules (0.4.1)

- Defaults now follow the spec: no daytime path light (Path Level (Day) 0), **Path Timeout** 45 s (was Light Ahead Hold, 120 s), **Ramp Time** 2 s, switches aren't path lights (**Path Lights on Switches**). A vacancy turns off **only the lights the driver turned on** (`st.mine`), unless the room has **Vacancy applies to all lights** (`room.vacancy_all`).
- **Warning** before a vacancy off: dim to half for **Warning Time** (20 s), then off; motion during it restores them and lengthens the room's timer (`st.boost`, read by `vacancy_timer`; reset once a room goes off cleanly). A switch stays on through the warning.
- **Hold**: a person changing a light puts its rooms on hold for **Hold Time** (30 min) or until vacant; off by hand in an occupied room holds it dark until vacant. Override Detected; `HELD_ROOMS` variable.
- **Pause** for the whole home, timed or until resumed (`settings.auto.paused_until`, kept across restarts): Insights Overview, Composer actions, PAUSE_AUTOMATION / RESUME_AUTOMATION / TOGGLE_PAUSE, the Automation Paused / Resumed events, `AUTOMATION_PAUSED` variable and conditional, the Automation property.
- Room rules (`AU.room_policy`; Setup tab room panel): **Automation** Full / Off only / On only / None; **Night mode** (bedrooms unless set: no automatic on in the Night and Late bands, no vacancy off for a person's lights); **Only after dark** (outside rooms unless set: from `lib/sun.lua` with the Latitude and Longitude properties, else the evening to early bands).
- Safety: never off with motion in the last 60 s; at most one command per light every 2 s (the last one waiting goes); an unreadable model makes Auto record only, with no lights switched, until it's replaced.

## Auto mode: lighting the way ahead (0.4.0)

- New mode **Auto** (`lib/auto.lua`): Shadow mode's decisions, done, while Shadow keeps scoring. At each move the rooms predicted next get their linked lights at the path level (lit ahead); a room lit ahead goes off again once they've gone another way and it isn't expected from where they are now (and nobody is in it), or when nobody reaches it within the Path Timeout (0.4.1). Into a room: its linked lights to their usual level. A room still for its vacancy time: its lights off (**Turn Off Empty Rooms**). Lights a person has changed since are theirs; lights shared with an occupied room stay on; rooms with control off are left alone.
- Each room's **Light ahead** slider (Setup tab, room panel; `room.ahead` 0-100, null = the home's Prediction Confidence): the chance it needs of being the next room, `1 - 0.9 × slider / 100` (100: 10%, 50: 55%), 0 = only once someone is in it (`SH.threshold`). Up to three rooms are lit ahead at once (`SH.AHEAD_MAX`). Shadow mode uses the sliders too.
- Commands: `RAMP_TO_LEVEL { LEVEL, TIME }` (1 s on, 3 s off), ON / OFF for a light marked as a switch, ACTIVATE / DEACTIVATE_SCENE for scenes; each marked with `RC.sent`, so it's tagged as the driver's.
- Learning with Auto: the tracker keeps the lights it lit (`tr.auto_lit`, `visit.auto`); a light it turned on counts as wanted at that level unless a person turned it off within 2 minutes (`visit.declined`, `MD.wanted`), so links don't fade just because people no longer touch the switch.
- **Path Level (Day)** (100: the usual level; every band other than evening, late, night and early). The Insights tab: Auto on the Mode switch (with a confirmation), the new settings, and Auto's tiles and decisions in the Shadow report (`ahead`, `ahead_used`, `ahead_off`, `auto_on`, `auto_off` in the day stats).

## Garage door (0.3.38)

- New opening type **Garage door** (`type = "garage"`): 2.4 m wide by default, widths now up to 6 m for every opening. Drawn as the closed panel in the wall plus a dashed outline of the door overhead, into the room **Flip side** picks (`swing`). For tracking it is a door like any other.

## Sitting still: dwell time, and occupied until they leave (0.3.37)

- Room **Dwell time** (Setup, room panel; `room.dwell` minutes, null = learned): the room stays occupied at least that long after its last motion (`TR.tick`, and the driver's vacancy timer for Shadow).
- Room **Stays occupied until they leave** (`room.until_exit`, up to `room.exit_max` minutes, 240 by default): a room with its own sensor stays occupied until someone is seen walking out: motion next door within 30 s of motion in it (or while a sensor in it that started within 30 s still shows motion), not in the first 15 s of the visit, or its door's contact opening. Then it empties on its usual timer; motion in it over 10 s after that waits again. A room watched through its neighbour (no sensor) is unchanged.
- Insights, Rooms: "once they've left (up to 4 h)" and **waiting for them to leave**.

## Motion sensors' hold times (0.3.36)

- Each motion sensor's **hold time** (how long it keeps showing motion after it last saw someone) is learned from how long its motions last: a low percentile (10%), over about the last 50 motions, once about 26 have been seen (`MD.hold_add` / `MD.hold`, kept in `model.devices[id].held`). A battery sensor learns 30 s or more; a wired lighting or security sensor 1 to 5 s.
- The tracker counts a clear as motion that hold time before (no earlier than the motion started), so vacancy timers, still gaps, light-off gaps and the sensor agreement check use when it really last saw someone. Rooms with battery sensors no longer stay lit up to a hold longer than rooms with wired ones.
- Moves: a sensor still showing motion in the room they came from (started within 10 minutes) counts as them just there, so a walk isn't missed while a battery sensor holds. The 30 s move window is still measured from the clear, as before.
- **Hold time** on the sensor's Setup panel: Learned (shows the value, or how many motions so far), Fast (2 s) or 15 s to 300 s (`device.hold`, null = learned). The Insights tab's Devices page has a Hold column.
- Forget everything and Relearn from history keep the hold times learned from more motions.

## The lock is kept (0.3.35)

- The Floorplan page's lock is saved with the button's view (`prefs.unlocked`, and the screen's own copy): it opens locked or unlocked as it was left. Switching At Start applies until the lock is first used.

## Floorplan page opens as it was left (0.3.33)

- The floorplan page draws the plan only once its saved view (show / hide, picture, icon size) is there: the copy the screen kept last time (localStorage, per button) at once, else after `/api/view`. It no longer shows everything and then hides what was turned off.

## Floorplan page linked to its button, room control by touch (0.3.32)

- The lock was missing because the main driver didn't know the page's Floorplan button (its registering was lost, or the page's requests reached the main driver directly). Now the button sends what it is and may do (KIND, LIGHTS, ROOMOFF, CONTROL, UNLOCKED) with every request it relays, and the page sends VIEW and BTN (?v=); `S.nav_button` uses the button it came through, else the page's button id, else the only Floorplan button. A page it still can't place says so in the column.
- Tap a room's tick to toggle its automatic control (`POST /api/room/control`; the button's new **Room Control** property, and Touchscreen Control). The rail's title is gone.

## Touchscreen layout, icon size, Control button rooms (0.3.30)

- The touchscreen views (main driver's button and the Floorplan button): the map on the left, a column on the right with floors, counts, lock, View and theme (a band along the top in portrait). View's settings open in the column itself, under the View button (the counts hide meanwhile), so nothing covers the map. No frosted-glass blur there: the Navigator web view drew it as noise.
- **Icon size** in View (60% to 200%, kept per button, `prefs.scale`): Plan's `iconScale` scales lights, sensors, contacts, AV tiles, control badges and device names.
- Control button: **Status** says what it switches and how many rooms Show was given (and any error filling the list); **Room Name** (typed) wins over Show, for when Composer doesn't show the list.

## Floorplan button tells the page when it can't pass a request on (0.3.29)

- With no Main Driver chosen, the Floorplan button answers the page itself (503, "Choose the Intelligent Occupancy driver in this button's Main Driver property") instead of leaving it to time out.
- **Page Requests** property: how many page requests came in, were passed on (to which device) and were answered. The main driver logs each page request it gets at Debug level.

## Control button is a plain toggle; Floorplan button page fixed (0.3.28)

- **Intelligent Occupancy Control** opens no page any more: a press (any command on its uibutton, SELECT, as Control4's Security Light) sends `IO_CONTROL_TOGGLE { DEVICE_ID, ROOM }` and the main driver toggles that room (or the whole home), then sends the icon back. Touchscreen Control = Not allowed stops it; the PIN can't apply to a plain button.
- **Intelligent Occupancy Floorplan** page answered "The driver didn't answer in time": the button driver only passed the page's requests on from ReceivedFromProxy. Like the Energy Dashboard View driver (which works on a controller), it now relays IO_API / IO_API_PART from ExecuteCommand too, whole, with REPLY_TO, and uses the main driver's device id once it answers.
- Both buttons register again 5, 15, 30, 60, 120 and 300 s later until the main driver answers (an update restarts drivers one after another, so the first can be lost).

## Doors in mid grey (0.3.27)

- Doors, sliding doors, archways and stairs are drawn in a mid grey (`--door`) in light and dark mode (blue while selected).

## AV icons as tiles (0.3.26)

- Each TV and speaker is a dark rounded tile with a light grey line icon, a little larger than before. On: in dark mode a purple edge, glow and icon; in light mode a solid purple tile with a white icon.

## AV icons on top (0.3.25)

- The rooms' TV and speaker icons are drawn last, over lights and sensors, each on a dark grey disc.
- The Lights and Sensors buttons are outlined as one (button and arrow) while on, and show only their name whatever the mode; the note under the plan lists only what's hidden.

## Sensors in disabled rooms are grey (0.3.24)

- A motion sensor whose rooms all have automatic control off (the rooms it covers, or its own room) is drawn light grey: no fill, no pulse, no motion colour. One that still covers a room under control is drawn as usual.

## Showing names: device and name, device only, name only (0.3.23)

- Lights and Sensors on the plan's show / hide buttons (Setup tab and the Floorplan button's View) have a menu: Device and name, Device only, Name only, Hidden (`show.lights` / `show.sensors`: false, "both", "device" or "name"; true from earlier is "both"). Name only keeps the device there to tap or drag, but draws its name in its place, lit while the light is on or the sensor sees motion. Names hides the room names.
- The Setup tab's choices are kept in the settings (`settings.setup.show`); the Floorplan button's in its view settings.

## Floorplan button: the locked plan, lights and room AV by touch (0.3.22)

- New companion driver **Intelligent Occupancy Floorplan** (`dist/intelligent_occupancy_floorplan.c4z`): the same button driver.lua as the Control button, built with `VIEW_KIND = "plan"`. Its web view is `setup.html?view=plan&v=<button>`: the plan, nothing editable.
- The page: show / hide names, doors, lights, sensors, AV and control; the floor's background picture on or off and its opacity (kept in the main driver per button: `settings.ui.views`, `/api/view`, `/api/view/prefs`); light / dark; a lock (Locked / Control on).
- Unlocked, a tap on a light sends it ON or OFF (`POST /api/light`); a tap on a lit TV or speaker asks to confirm, then sends ROOM_OFF to the linked Control4 room (`POST /api/room/off`). The main driver only does either for a request that came through a Floorplan button (REPLY_TO) whose Light Switching / Room Off property allows it; its own button and Control buttons can't.

## Room names and icons can be moved (0.3.21)

- Select a room on the Setup tab's Floorplan: its name, its TV and speaker, and its control badge get dashed outlines and can be dragged. Saved in the floorplan as `room.marks = { name, av, ctl }` (metres; each missing = its usual place). They move with the room; **Put back** on the room's panel clears them. Shown in the same places on touchscreens.

## Sensors and lights stop at walls (0.3.20)

- Rooms whose edges touch are one open-plan space (the same rule as the open-plan joins). A motion sensor's rooms (`coveredRooms`) are worked out only within the space it is in: its room (or, on a wall line, the room it faces, `sensorPoint`) and the rooms open plan to it, carried on room to room. A wall gap stops it; doors count as walls.
- On the plan, a sensor's range and pulse, and a light's glow, are clipped to that space (a light's glow also to the rooms it's marked as lighting).
- Opening the Setup tab works out again the rooms of sensors that weren't chosen by hand; any change shows as unsaved, with a notice, until saved.

## Room variables follow the rooms (0.3.19)

- `IO.del_var` always asks Control4 to delete: variables stay in the project across restarts, so a room renamed or deleted after a restart used to leave its old `<Room> Occupied` behind.
- At start-up and after each floorplan save, any `... Occupied` or `... Automatic Control` variable that isn't a current room's is removed (from the driver's `Variables` table).
- While the saved floorplan can't be read, nothing is removed: no room variables, no room events (deleting an event deletes its programming), no keypad connections.

## Automatic control on and off, keypads, schedule, Control button (0.3.18)

- Whole home and per room (`lib/control.lua`, saved in `settings.control`). A room is controlled while the home and the room are both on. Auto mode leaves rooms that are off alone (`ctx.held`); Shadow mode still scores them (from 0.4.5).
- Keypads: Button Link connections as in Control4's Security Light driver (`DO_CLICK`, `REQUEST_BUTTON_COLORS`, `BUTTON_COLORS` with NOTIFY, `MATCH_LED_STATE`). Whole home on 500 to 502 in driver.xml; each room's three added with `C4:AddDynamicBinding` from 1000 (slots kept by room id in persist `ctl_rooms`, renamed with `C4:RenameBinding`, removed with the room). LED colours from four COLOR_SELECTOR properties.
- Programming: ENABLE / DISABLE / TOGGLE_CONTROL, ENABLE / DISABLE / TOGGLE_ROOM_CONTROL (Room: DYNAMIC_LIST, `GetCommandParamList`), four events appended, variables, the CONTROL_ENABLED conditional.
- Floorplan: `ctl:<room>` in `/api/live`; a badge per room, hatched when off. Setup tab: Control page (switches, schedule, keypads), a switch on each room's panel.
- Schedule: entries at HH:MM on chosen days, for the home or rooms; checked every 30 s; after a restart, missed entries since the last change by hand (or the last entry run) are caught up, up to a day back.
- Companion driver **Intelligent Occupancy Control** (`drivers/control`, `dist/intelligent_occupancy_control.c4z`): a uibutton whose web view is the main driver's `control.html`; registers with IO_REGISTER_VIEW, relays the page's IO_API with REPLY_TO, icon states enabled / disabled / partial / offline. Touchscreen changes need the Touchscreen Control property (and the Touchscreen PIN, if set).

## Motion sensor proxy names (0.3.17)

- Motion sensors are found by either proxy name, `contactsingle_motionsensor_c4.c4i` or `contactsingle_motionsensor.c4i` (NYCE's Zigbee sensor, `MotionSensor_zb_nyce_3043.c4i`, uses the second); contact switches likewise. Both are offered in the Motion Sensors and Contact Sensors properties.

## Room audio and video (0.3.16)

- Each plan room shows the audio and video of a Control4 room (`roomdevice.c4i`): the one with the same name, or the one chosen on the room's panel or the Rooms page (`c4room` in the floorplan: a device id, 0 = none). Ported from the Energy Dashboard driver's `lib/rooms.lua` (`lib/avrooms.lua`).
- The room's `CURRENT_SELECTED_DEVICE`, `CURRENT_AUDIO_DEVICE`, `CURRENT_VIDEO_DEVICE` and `POWER_STATE` variables (1000, 1001, 1002, 1010) are watched with listeners and read again every 5 minutes; its bindings (1 = TV, 2-5 = audio) say whether it has a TV, speakers or both.
- On the plan, a TV and / or speaker in the room's corner lights up while it's on: the TV for a video source, the speaker for music or for a TV's sound through separate speakers. On the Setup tab and on touchscreens; **AV** on the plan's toolbar hides them.
- `AV_ON_ROOMS` variable: the plan rooms whose audio or video is on. Nothing is sent to a room.

## Contact sensors (0.3.6)

- Door devices: any other driver (a door or garage Experience button) chosen on the Devices page with the variable that says it's open (`/api/project/devices`, `/api/project/vars`, `/api/doors`; saved in the settings); then a contact.
- Motion sensors: STATE 0 (open) = motion, 1 = clear (Invert swaps); shown light orange on the plan while they see motion, with a faint blue pulse while clear (Settings: Sensor pulse when clear).
- `contactsingle_contactswitch_c4.c4i` (or `contactsingle_contactswitch.c4i`) found in the project or chosen in the Contact Sensors property; STATE watched (1 closed, 0 open; Invert swaps).
- On a door: opening it moves the person to the other side, and a sensorless room behind it is watched through it. In a room: opening counts like motion there. Logged as `{ c, o }` events.

## Advanced Lighting scenes (0.3.1)

- Scenes on the plan, each with a room (`lib/scenes.lua`). Found from the Advanced Lighting agent (`GetDevices`), listened for through its documented events (`RegisterDeviceEvent`: Activated = id × 5, Deactivated = id × 5 + 1, Invoked = id × 5 + 4), imported from a list, or added by hand; run with `ACTIVATE_SCENE` / `DEACTIVATE_SCENE` / `TOGGLE_SCENE { SCENE_ID }`.
- Learned like lights (key `s<agent>_<id>`); the light changes a scene makes are tagged as the scene's; Shadow mode would run linked scenes.

## Phase 3 (0.3.0)

- **Shadow mode**: learns as Record does, and works out what it would do (`lib/shadow.lua`): the next room at each move (when sure enough), path lights, lights on at each visit, lights off when a room empties. Each is scored against what people did, kept by day with the model.
- **Shadow report** on the Insights tab: next room right, lights on as people wanted, turned off too early, light time saved; each day, each room, the latest decisions, and the gate for Auto (70% right and at most 0.5 rooms predicted for nobody per prediction in each main room, over 20+ predictions; from 0.4.7), and what the scores would be at other confidence levels.
- Prediction Confidence and Path Level properties; `PREDICTED_ROOM` and `PREDICTION_SCORE` variables; a Prediction score conditional.

## Phase 2 (0.2.x)

- **Record mode**: every motion and light change goes to an event log (a file a day, 30 days), tagged by who made it (person, scene, no one about). The tracker (`lib/tracker.lua`) turns it into visits, moves, still gaps and vacancies using the floorplan; the model (`lib/model.lua`) counts them by room and time band (`lib/bands.lua`), fading with a half-life. Relearn from history rebuilds the model from the log.
- **Insights tab**: mode, progress, rooms, routes, devices' learning states, the event log, learning settings.
- **Programming**: Mode, events (room events with stable ids), variables, conditionals, commands.
- Each device has a learning state (Learning, Ready) for devices added later.

## Phase 1 (0.1.x)

- **Setup tab** (Composer): floors, rooms (rectangles, any shape, or found in a floorplan picture: Set the scale, Find rooms, Split room), doors, archways and stairs, a background picture per floor, and lights and motion sensors placed on the plan. Undo and redo, snap to grid, zoom and pan.
- **Devices** found in the project (`C4:GetDevices`, or `GetDevicesByC4iName` on older systems) plus the **Lights** and **Motion Sensors** properties. Their level and state variables are watched with variable listeners (read again every 5 minutes) and shown live on the plan.
- **Checks** before Record: lights with no sensor, sensors that never reported, devices gone from the project, rooms cut off from the rest.
- **Storage**: floorplan and settings each saved twice (project persist value and a file on the controller), the newer readable copy wins, an unreadable copy is never overwritten until the user saves. Undo last save. Backup and restore (floorplan, pictures, settings).
- **Navigator**: the driver's button opens the plan read-only with lights and sensors live (Navigator bridge, so at home and away).
- The driver **never sends a command to a light** in this version.

## Build and test

```bash
npm install
```

```bash
npm test
```

```bash
npm run build
```

`npm test` runs the page's geometry and room-finding tests (`tests/*.test.mjs`) and the Lua tests in Node (fengari, Lua 5.3) and again under real Lua 5.1, the controller's version, when `lua5.1` is installed (`apt-get install lua5.1`). Lua 5.3 accepts things 5.1 refuses, so the 5.1 run matters.

The build writes `dist/intelligent_occupancy.c4z` and a standalone copy of the page in `dist/pages/`.

To try the page in a browser against the real driver.lua (run through fengari, with a sample home whose sensors and lights change every few seconds):

```bash
npm run build && node tests/sim_server.js
```

Then open http://localhost:8765/ (add `?view=1` for the touchscreen view, or open `/insights.html`). `LEARN=1` starts in Record mode with three weeks of weekday mornings learned; `SHADOW=1` adds two weeks in Shadow mode. `EMPTY=1` starts with no floorplan, `STILL=1` stops the walking about, `FAIL_RATE=0.2` makes a fifth of requests fail.

## Files

| Path | What it is |
| --- | --- |
| `drivers/main/driver.lua` | The driver: settings, floorplan storage, devices, page API, commands |
| `drivers/main/lib/floorplan.lua` | Checking what the page sends, the room graph, the setup checks |
| `drivers/main/lib/devices.lua` | Finding lights and sensors, their variables and live state |
| `drivers/main/lib/store.lua` | Saving a document in two places and loading the newer copy |
| `drivers/main/lib/recorder.lua`, `evlog.lua` | Who changed a light; the daily event log |
| `drivers/main/lib/tracker.lua`, `model.lua`, `bands.lua` | From events to visits and moves; the learned counts; time bands |
| `drivers/main/lib/shadow.lua` | Shadow mode: predictions, would-be actions and their scores |
| `drivers/main/lib/auto.lua` | Auto mode: lighting ahead, rooms people are in, wrong guesses and empty rooms, holds, the room rules |
| `drivers/main/lib/sun.lua` | Sunrise and sunset from latitude and longitude |
| `drivers/main/lib/scenes.lua` | Advanced Lighting scenes: keys, the agent's events, finding agents and scene lists |
| `build/driverxml.js` | driver.xml: properties, actions, events (append only) |
| `build/make_icons.py` | Draws the icons in `build/assets` (committed; the build doesn't need Python) |
| `web/insights/` | The Insights page |
| `web/setup/` | The Setup page (React): `plan.jsx` is the canvas, `geom.js` the geometry, `autorooms.js` finds rooms and doorways in a picture |
| `tests/` | Lua tests (`test_*.lua`, run in Node through fengari), `c4mock.lua`, the simulator |
| `docs/driver.md` | The driver's Documentation tab |
| `docs/spec.md` | A copy of the spec (the Claude Doc is the live copy) |

## Not done yet

- Auto mode: new devices joining while the rest of the home stays in Auto (Learning sensors only keeping a room occupied; Replace and Learn like). Pause from a touchscreen (only the Insights tab, Composer and programming now).
- Confirm on a controller: the light proxy's RAMP_TO_LEVEL { LEVEL, TIME } from `C4:SendToDevice` (Auto mode).
- The Live page, and a separate button driver.
- Confirm on a controller: which variables door_autolock.c4z and the garage driver share, and their values; the contact sensor's STATE (1 = closed is assumed); C4:AddEvent renaming an existing event in place; the Advanced Lighting agent's driver file name (found by `advanced_lighting` in it); whether it answers any request for its scene list (`GET_SCENES` and similar are tried).
- The driver's own web server for a plain browser (port 14741).
- Schedule entries at sunrise or sunset (only fixed times now).
- Confirm on a controller: the light proxy's ON and OFF commands from `C4:SendToDevice`, and ROOM_OFF to a room (from the Energy Dashboard driver, also unconfirmed there).
- Confirm on a controller: dynamic Button Link connections (`C4:AddDynamicBinding`) keep their keypad bindings across restarts and renames; `GetCommandParamList` fills the Room list in programming.
- Room audio and video as a sign that someone is in the room (it is only shown for now, not learned from), and per-room AV events and conditionals.
- Confirm on a controller: `C4:GetDevices` with a `C4iNames` filter, the proxy names in the Lights and Motion Sensors properties, and the light and motion sensor variable ids (marked SDK CHECK in `lib/devices.lua` and `lib/c4io.lua`).
