# Intelligent Occupancy

Version 0.4 (phases 1 to 4 of the plan). Copyright MechNizm Creative Studios.

Intelligent Occupancy learns how a household moves through the home, then lights the way ahead and turns lights off in empty rooms. You draw the home, place every light and motion sensor on it, and then switch to **Record** mode: the driver watches motion and light changes and learns which rooms people move between, which lights they use, and how long rooms stay occupied. Then **Shadow** mode: it goes on learning and works out what it would do, and scores itself against what people actually did. Then **Auto** mode: it does it. **Only in Auto mode does the driver switch lights by itself.**

## Getting started

1. Add the driver to the project.
2. Open the driver's **Setup** tab. The driver looks for the project's lights, motion sensors and contact sensors by itself. If one is missing, add it to the **Lights**, **Motion Sensors** or **Contact Sensors** property, and it appears on the Setup tab.
3. On the **Floorplan**, start from a picture of the plan, or draw it:
    - **From a picture:** press **Add a floorplan picture** on the card an empty floor shows (or Add picture on the Floor panel). **Draw it myself** closes the card; the **Picture** button above the plan opens it again to replace, rescale or remove the picture, or find the rooms again. Use **Set the scale**: click both ends of a wall you know the length of (or drag from one end to the other) and type its length. Then press **Find rooms**: the driver traces the rooms and doorways in the picture and adds them as ordinary rooms, which you then name, reshape or delete. Undo takes them all away again.
    - **By hand:** **Room** drags out a rectangle, **Room shape** places corners one click at a time.
    - Name each room and choose its type. **Split room** (on a selected room) cuts a room in two along a line and puts an archway between the halves, for an open-plan area or an archway the picture joined up.
4. Rooms drawn against each other (their edges meet) are **open plan**: joined, with no wall, shown by a dotted line. A gap between two rooms' edges is a wall: add the doors, archways and stairs through it with **Door or stairs**: click on the wall between two rooms. A click on a room's edge with no room beside it makes stairs; choose the room they lead to on the right. Doors are drawn as on a plan (jambs, the open leaf and its swing); set each one's width, and use **Flip swing** and **Swap hinge** to match the real door. A **Sliding door** is drawn as two panels in the wall with an arrow the way it opens; **Swap side** and **Flip panels** match it to the real one. A **Garage door** (2.4 m wide unless set, up to 6 m for a double) is drawn as its panel in the wall, with a dashed outline where it runs overhead when open; **Flip side** picks the room it rolls up into. It joins two rooms like any door, so a garage door to the outside needs a room on the other side (a driveway), or mark the garage **Not connected**. A garage roller driver added as a door device and placed on it works like a door contact.
5. Drag each light and motion sensor from the **Devices** list onto the plan, or press **Place** and click where it is. Set each sensor's range (and its field of view, if it only looks one way); the rooms it covers are worked out from that. A sensor glows light orange on the plan while it sees motion, and shows a slow, faint blue pulse while it's clear (turn that off with **Sensor pulse when clear** in Settings). Control4 motion sensors report their contact as open (STATE 0) while they see motion; if one shows motion the wrong way round, tick **Reports motion the other way round** on its panel.

   **Hold time.** Sensors don't all clear at the same speed. A battery motion sensor typically keeps showing motion for 30 s or more after it last saw someone, and reports nothing new in that time; a wired lighting or security sensor clears within a few seconds. The driver learns each sensor's hold time from how long its motions last (shown on its panel, and in the Hold column on the Insights tab's Devices page, after about 26 motions), and counts each clear as motion that long before. So a room empties after its vacancy time whatever kind of sensor it has, and the still gaps it learns from are the same for both kinds. A sensor still showing motion next door also counts as someone just there when they walk into the next room, so a walk isn't missed while a battery sensor holds. If you know a sensor's hold, choose it in **Hold time** on its panel (**Fast** for a wired sensor); **Learned** goes back to the learned value. Hold times are about the sensors, not the household, so **Forget everything** and **Relearn from history** keep them.
6. Walk around the home. Each sensor lights up on the plan when it sees you, and lights glow at their level.
7. Press **Save**. The **Checks** page says when the plan is ready for Record mode.
8. On the **Insights** tab, set Mode to **Record** (or use the Mode property). Leave it recording for two to four weeks of normal living.
9. When Learning Ready fires (80% learned), set Mode to **Shadow** and watch the **Shadow report** until it says the predictions are good enough for Auto mode.
10. Set each room's **Light ahead** slider (the room's panel on the Setup tab), then set Mode to **Auto**.

## The Setup tab

| Page | What it's for |
| --- | --- |
| Floorplan | Draw floors, rooms, openings; place lights and sensors; see them live. Hover over a tool to see what it does. **Names**, **Doors**, **Lights** and **Sensors** above the plan hide or show them, to draw without them in the way. The Devices list shows the devices **Not placed** yet, the ones **Placed** on the plan, or **All**. To remove a room's corner, double-click it, or click it and press Delete (or Remove corner on the right). Ctrl+Z undoes, Ctrl+S saves. |
| Rooms | Every room with its lights, sensors and openings. Manual only and Not connected are set here or on the plan. |
| Devices | What the driver found, the variables it watches, and where each device is on the plan. |
| Scenes | Advanced Lighting scenes: find, listen for or import them, give each a room, and test them. |
| Checks | What must be right before Record mode can start. |
| Settings | Snap to the grid, Debug level. |
| Backup | Download or restore a backup (floorplan, pictures, settings); go back to the save before the last one. |

A background picture (a photo or export of the real plan) can be added to each floor. It is shrunk to 1600 pixels and saved on the controller.

**Find rooms** works best on a plain plan with dark walls. It leaves each wall as a gap between the rooms either side, with the doorways it finds in it. Its settings: **Widest doorway to close** (0.8 m): gaps up to this wide are doorways; wider openings join rooms together (split them afterwards), and a hall narrower than this is lost. **Ignore thin lines** drops furniture, dimensions and hatching drawn in thin lines. **Square up corners** makes walls within 12 degrees of level or upright exactly so.

## Advanced Lighting scenes

A room can be lit by an Advanced Lighting scene rather than its single lights. The **Scenes** page of the Setup tab lists the scenes the driver knows, each with its room:

- **Look for scenes** finds the Advanced Lighting agent and asks it for its scenes. Control4 doesn't document a way to do this, so it may come back empty; **What the agent answered** shows what it said.
- **Listen for scenes** is the sure way: for 10 minutes the driver listens to the agent, and every scene you run (from a keypad, a touchscreen or the app) appears with its ID, ready to add.
- **Import a list** takes lines of `ID, name, room`. **Add a scene** adds one by hand.
- **Activate** and **Off** run a scene through the agent (ACTIVATE_SCENE / DEACTIVATE_SCENE), to check it's the right one. **Now** shows whether it is active.

Scenes save with the floorplan. While recording, the driver logs each scene run and learns it like a light: in which rooms and at which times people run it. The light changes a scene makes are tagged as the scene's, so they aren't counted again as a person's. Shadow mode then says it would run the scene (for example "Into Kitchen: would turn on Kitchen Bright") instead of the single lights.

## Contact sensors

Contact sensors (`contactsingle_contactswitch_c4.c4i`, such as door reeds) are placed on the plan like motion sensors:

- **On a door:** placed within 80 cm of a door, archway or stairs, a contact attaches to it (or choose its door on its panel). Its door opening means someone is going through: from the room they're in to the other side. A room with no motion sensor behind that door (a toilet) is watched through it: the door opening from outside means they're in, and opening again (or motion next door) means they've come out.
- **In a room:** not on a door, its door opening counts like motion in that room (a pantry, a wardrobe).
- Each shows **Open** or **Closed** live on its panel; **Reports open the other way round** swaps them if needed.

### Door devices

Doors run by other drivers, such as a garage roller or front door Experience button (`door_autolock.c4z` and similar), are added on the Setup tab's **Devices** page: **Add a door device**, choose the device, then choose the variable that says whether it's open (the one that looks right is picked for you; open and close the door and press **Read again** to check). From then on it works exactly like a contact sensor: place it on its door on the plan. Open counts as open, opened, opening, up, 0 or false; closed as closed, shut, down, secure, 1 or true. If it reads the wrong way round, tick **Reports open the other way round**. A device that shares no variables can't be watched; use the door's own contact sensor instead.

## Extract fans

A bathroom's extract fan can be on a light driver, a fan relay or a fan Experience button. Add it on the Setup tab's **Devices** page: **Add an extract fan**, choose the device, its type (Light driver, Fan relay or Fan Experience button) and the variable that says whether it's running. The one that looks right is picked for you: LIGHT_LEVEL for a light driver, STATE for a relay. Turn the fan on and off and press **Read again** to check. Running counts as a number over 0 (a light's level, a relay's 1), or on, true, closed, active or running. **Off command** is what the driver sends to turn it off: OFF for a light driver, OPEN for a relay, and whatever the button driver takes (it is only sent while the fan is running, so a toggle such as SELECT works too).

A light driver chosen as a fan is a fan only: it is no longer one of the room's lights, so it is never learned from, lit ahead or turned on. If it was already on the plan as a light, the checks ask you to remove that light; place the fan instead. Then place the fan in its room on the plan (Extract fans in the device list). It turns while it runs. If it shows the wrong way round, tick **Reports running the other way round** on its panel.

Two settings on the room's panel, shown once a fan is placed in it:

- **Dwell time while the fan runs**: while the fan is running, someone is probably in the shower, out of the sensor's sight, so the room stays occupied at least this long after its last motion (in place of its usual time when that is shorter). The lights stay on. This works in every mode, since it is how long the room counts as occupied.
- **Fan run-on**: in Auto mode, a fan left running once the room is empty is turned off after this long. It is counted from when the room empties, or from when the fan is turned on in an empty room (and from a restart of the driver). Motion in the room starts it again from the next time the room empties. Nothing is turned off while automation is paused, while the room's automatic control is off, or when its Automation is On only or None. The driver never turns a fan on. Each run-on shows as **fan off** in the Shadow report's latest decisions.

## Automatic control on and off

Automatic control can be turned on and off for the whole home and for each room. A room that is off is left alone: Auto mode won't touch it. The driver goes on learning there, and Shadow mode goes on scoring what it would have done, so you can see how well the room is learned before turning control back on. Those decisions are marked "control off: not done" in the Shadow report. A room is controlled only while both the whole home and the room itself are on.

- **On the floorplan:** on the room's name: green where control is active; red, with the room hatched, where it's disabled; amber where the room is on but the whole home is off. The arrow beside **Control** chooses how: **Name in a pill** (a green outline, or filled red or amber when off) or **Dot and caption** (a coloured dot before the name, with Auto on, Auto off or Home off under it). With room names hidden, a coloured dot shows it. On touchscreens, tap the name (unlocked) to turn the room's control on or off. A motion sensor whose rooms are all off is drawn light grey, with no fill and no pulse. **Control** on the plan's toolbar hides them.
- **On the Setup tab:** the **Control** page has the whole-home switch, a switch for each room and the schedule; each room's panel on the Floorplan has an **Automatic control** switch too. These take effect at once (no Save needed).
- **Keypads:** on the driver's Connections tab, bind a keypad button to **Whole home: Enable / Disable / Toggle automatic control**, or to the same for a room (each room gets its own three, named after it). The LED follows the state, in the colours set in the properties: **Enabled LED Color**, **Disabled LED Color**, **Whole Home Off LED Color** (a room's Toggle button while the room is on but the whole home is off) and **Button Off LED Color**.
- **Programming:** the commands Enable, Disable and Toggle automatic control (whole home), and Enable, Disable and Toggle automatic control in a room (choose the room). Events **Control Enabled**, **Control Disabled**, **Room Control Enabled**, **Room Control Disabled** (with the room in `LAST_CONTROL_ROOM`). The "Automatic control is on" conditional.
- **Touchscreens and the app:** add the **Intelligent Occupancy Control** driver: a toggle button for one room (or the whole home), whose icon shows the state; a press turns it on or off. **Touchscreen Control** allows or blocks presses (a button can't ask for the **Touchscreen PIN**).
- **Schedule:** on the Control page, entries that turn control on or off at a time of day, on chosen days, for the whole home or chosen rooms (for example: off for the whole home at 23:00, on again at 06:30 on weekdays). Between entries it can still be changed by hand. After a restart, an entry missed while the controller was off is caught up, unless control was changed by hand since.

The state is saved with the settings (twice: in the project and as a file), so it comes back after a restart.

## Room audio and video

Each room on the plan can show what its Control4 room's audio and video are doing. It uses the Control4 room with the same name, or choose another (or **None**) under **Control4 room** on the room's panel, or in the **Audio & video** column on the Rooms page.

- A **TV** lights up while a video source is on in that room.
- A **speaker** lights up while music (or any audio source of its own) is playing, or while the TV's sound comes through separate speakers.
- While the room is off they are drawn faint. A room with only a TV shows only the TV; one with only speakers, only the speaker (worked out from what is connected to the room in Composer).
- They show on the Setup tab and on touchscreens and in the app. **AV** on the plan's toolbar hides them while drawing.

The driver only watches the rooms; it never turns anything on or off.

## What the plan shows

The buttons above the plan show or hide room names, doors, lights, sensors, the rooms' TVs and speakers, and automatic control. **Lights** and **Sensors** have an arrow beside them with a menu: **Device and name**, **Device only** (no names), **Name only** (the name in place of the device: it lights up while the light is on, or the sensor sees motion) and **Hidden**. A note at the bottom of the plan says which kinds are hidden. The choices are kept, the Setup tab's in the driver's settings and the Floorplan button's for that button.

## Moving a room's name and icons

Each room's name (with its control state) and its TV and speaker have a usual place (the name top left, the icons in the corners). Where one of them overlaps a light, a sensor or another room's name, select the room on the Floorplan: dashed outlines appear round them, and you can drag each one where you want it. Save the plan to keep it. They move with the room when you drag the room, they're shown in the same places on touchscreens, and **Put back** (Name and icons, on the room's panel) returns them to their usual places.

## What sensors see and lights reach

Rooms drawn so their edges touch are one open-plan space; a gap between rooms is a wall. A motion sensor sees only within its own space: its room and the rooms open plan to it, not through a wall or a door. So the rooms it covers (worked out from its range) stop at the walls, and on the plan its range is drawn only inside that space. A light's glow is drawn the same way (plus any rooms it's marked as lighting). If a sensor really sees further, through a doorway that's always open, tick the rooms by hand on its panel.

A sensor that covers more than one room counts its motion in every one of them: each of those rooms becomes occupied, and stays occupied while the sensor shows motion, so each room's lights come on and stay on. For learning moves it picks one room (the room someone is already in, or one next to it), since it can't tell which room they're in. A room that counted as occupied only through such a sensor, with nobody switching a light there and no motion from a sensor of its own, isn't learned from. To keep a room's lights off when only the next room is in use, untick that room on the sensor's panel.

When you first open the Setup tab after updating to 0.3.20, sensors whose rooms change under this rule show as unsaved changes; check them and Save.

## Rooms without a sensor

A room with lights but no motion sensor of its own (a toilet or laundry off the hall) can be **Watched through** the room next door, on the room's panel. When that room's sensor sees someone and, within 90 seconds, a person turns on a light in this room, they're in here; it stays occupied until the room next door sees them again (or its lights are turned off, or an hour passes). Such a room is no longer a problem in the checks.

**Rooms where people sit still** (a study or a studio), on the room's panel:

- **Dwell time**: the shortest time the room stays occupied after its last motion, instead of the learned time when that's shorter.
- **Stays occupied until they leave**: once someone is in, the room stays occupied however still they sit, until they're seen walking out: motion in a room next door within 30 seconds of motion in here (or while its sensor still shows it), or its door opening. Motion next door while the room has been still is someone else, so they're still in there. Once they've walked out, the room empties on its usual time (or its dwell time). Motion in here more than 10 seconds after that means someone is still in, and it waits again. **But no longer than** (4 hours by default) covers a way out that the sensor missed. It works best for a room whose only way out is through one room (the panel says so). The Insights tab's Rooms page shows it, and "waiting for them to leave" while it is.

## Checks before Record

- Every room with a light has a motion sensor covering it, a contact sensor on its door or in it, is **Watched through** a neighbouring room that has one, or is marked **Manual only**.
- Every placed device is still in the project, and every placed sensor has reported.
- All rooms are joined by doors, archways, stairs or open plan, unless a room is marked **Not connected**.
- Warnings (not problems): a sensor that covers no room, a light outside any room, a room with no openings, a scene with no room.

## Record mode and the Insights tab

While recording, every motion and light change is written to an event log (one file a day, kept 30 days) and learned from. Each light change is tagged with who made it: **a person** (also when several lights in the same room change together, such as a touchscreen or keypad doing the room's lights), **a scene or programming** (an Advanced Lighting scene ran, or lights in other rooms changed within 1.5 s), **no one about** (no motion anywhere for 3 minutes: a timer or the app from away), **programming** (a light ticked **Switched by programming** on its panel, such as a porch light your programming turns on from a camera's motion: the driver can't see that motion, so tick it and the light is never learned from and the driver leaves it alone), or later **this driver**. Only changes by a person count as what people want.

What is learned, separately for each time of day (six bands, weekdays and weekends):

- **Routes**: which room people go to next, from the last room and from the last two rooms.
- **Lights**: in each room, which lights people turn on and how bright. A light is linked once it was turned on in 70% of 8 or more visits.
- **Vacancy**: how long a still room counts as occupied, from how long people sit still there (between 2 and 30 minutes by default).

Counts fade by half every 30 days (Learning Fade), so a new routine takes over in a few weeks. Each light and sensor has its own learning state (Learning, then Ready), so devices added later join a home that is already learned.

| Insights page | What it shows |
| --- | --- |
| Overview | Mode, learning progress, who is where now |
| Rooms | Visits, linked lights, how long a still room counts as occupied and its dwell time, for a time of day; set a light's level and the room's times; Forget a room |
| Routes | Moves between rooms for a time of day |
| Devices | Each device's learning state |
| Event log | The latest events and who changed each light |
| Learning settings | Fade, vacancy limits, times of day; Relearn from history; Forget everything |

**Setting a light's level.** On the Rooms page, every light and scene placed in the room on the plan has a picker, including ones nothing has been learned for yet (they read **not yet**) that reads **Learned: N%**, the level Auto turns it on to at that time of day. Choose **Set: N%** to use your own level there instead (only for that room, light and time of day), **Set: 0% (stays off)** to keep that light off there at that time, and **Learned** to go back. A set level also links the light there (**linked (set)**), so Auto turns it on at that time of day even before it has learned to. The learned level keeps being learned beside it from the levels people choose by hand.

**Setting a room's times.** On the same page, **Counts as empty after** reads **Learned: N min** (or **Default** until it has learned), how long the room may be still before it counts as empty at that time of day; choose **Set: N min** to use your own time there. **Dwell time** reads **Setup: N min** (or **Setup: none**), from the room's Setup panel; choose **Set: N min** or **Set: none** to change it for that time of day only. The longer of the two applies. Choose the first entry in either to go back.

**All times**, beside each of these pickers, uses the choice shown at every time of day (it asks first, as it replaces what's chosen at the other times).

**Write the learning report to the Lua log** (Composer's Actions tab) prints, one line per room, sensor and light, what the driver has learned so far: each room's visits by time of day, its Auto settings and the lights learned there in each time band (the share of visits each was turned on in, and whether it is linked), each sensor's rooms and how many motions it reported in the last 7 days, and the devices that aren't on the plan. Open the driver's **Lua** tab first, run the action, then copy the lines between the two markers from Lua Output and send them to the driver developer.

With **Debug Level** set to Info, the Lua log also says why no light was turned on when someone came into a room in Auto mode, for example `Auto: Hall entered, no light turned on: no light is linked to it for Weekend evening yet (Hall Pendant on in 55% of 6 visits; ...)`.

**Relearn from history** rebuilds everything learned from the event log, with the floorplan and settings as they are now. The learned model is saved every 10 minutes, in the project and as a file; an unreadable copy is never saved over.

## Shadow mode

Shadow mode records and learns exactly as Record does. On top of that, at each move into a room it predicts the next room, if it is sure enough (Prediction Confidence, 60% by default, with 10 or more moves seen), and works out the path lights it would turn on there. These are that room's linked lights, at the path level: Path Level (Evening) in the evening, Path Level (Night) late, at night and early; none in the daytime. At each visit it works out which lights it would turn on, and at each empty room which it would turn off.

The **Shadow report** on the Insights tab scores the last 7 days:

| Score | What it measures |
| --- | --- |
| Next room right | Of the moves it predicted, the share where the person went to that room; and how many moves it was sure enough to predict |
| Lights on, as people wanted | Lights it would have turned on that a person did turn on; ones nobody wanted; ones people turned on that it wouldn't have |
| Turned off too early | Empty rooms someone came back to within 2 minutes of its off |
| Light time saved | Time lights stayed on in rooms it would have turned off |

It is **ready for Auto mode** when, in each main room (the rooms most predicted moves start from), the next room is right at least 70% of the time **and** no more than 0.5 rooms per prediction were predicted for nobody, over 20 or more predictions. The second rule stops a low confidence passing just by lighting every room: when it predicts two rooms and one is right, the other counts as one room for nobody. The report also shows each day, each room (with its **For nobody** count), and its latest decisions in plain words. In Auto mode those decisions include **stayed dark**: someone came into a room and no light was turned on, with the reason (paused, on hold, the room's settings, or no light linked to it at that time of day yet, with what it has learned so far). Lights come on only at the start of a visit; motion in a room that still counts as occupied from earlier gets a stayed dark entry once a visit, saying since when it has counted as occupied. When a room empties and lights in it are left on, a **stayed on** entry says why (paused, the room's settings, motion in the last minute, or for each light: it also lights a room someone is in, or this driver didn't turn it on). Both kinds also show in the event list (Latest) on the Insights tab, among the motion and light events; they aren't written to the event log files.

**What if it were more or less sure.** The report also scores the same moves as if Prediction Confidence were 80, 60, 50, 40, 30 or 20% for every room. A lower level predicts more often and can light two or three rooms at once, so more predictions are right, but more rooms are lit for nobody. Each row says whether that level would pass the gate; **Use** sets Prediction Confidence to it. Rooms with their own Light ahead slider keep it. The table fills from the first moves after the update, and changing the setting doesn't rescore the past, so the main report fills again from then.

## Auto mode

Auto mode learns and scores itself as Shadow mode does, and switches the lights:

- **Lighting the way ahead.** At each move into a room, the rooms people are likely to go to next have their linked lights turned on at the path level, so people walk into a lit room. A light already on is left as it is. The path level is Path Level (Evening) in the evening, Path Level (Night) late, at night and early, and Path Level (Day) in the morning and afternoon (0 by default: no path light in daylight). It is never brighter than the room's usual level. Lights that are only switches (on or off) aren't used as path lights unless **Path Lights on Switches** is Yes.
- **In the room.** When someone comes in, the room's linked lights go to their usual level for that time of day (up from the path level, or on from off), over the **Ramp Time** (2 s).
- **Wrong guesses.** When they go another way, a room lit ahead that is no longer expected from where they are now, and that nobody is in, goes off again. A room lit ahead that nobody reaches within the **Path Timeout** (45 s) goes off too.
- **Empty rooms.** When a room has been still for its vacancy time (**Turn Off Empty Rooms**), the lights the driver turned on there dim to half for the **Warning Time** (20 s), then go off. Motion during the warning brings them back, and the room waits longer before it counts as empty next time. Only the lights the driver turned on are turned off, unless the room has **Vacancy applies to all lights**. A light shared with another room stays on while that room is occupied.

**Changing a light by hand** puts its room **on hold** for the **Hold Time** (30 minutes), or until the room is empty: the driver neither turns lights on nor off there, and fires Override Detected. Turning **every** light in an occupied room off by hand depends on the room's **Turned dark by hand** setting (on its panel on the Setup tab). **Lights back on at the next motion** (every room but bedrooms, unless set): the room counts as empty straight away, with no hold, so after the Manual Off Delay the next motion there is a new visit and turns its lights on again. For a minute, motion seen only by a sensor it shares with the room next door (them walking out) doesn't count there. **Stay dark until empty** (bedrooms, unless set): the room stays on hold, dark, until it is empty, so the driver never fights someone who turned the lights off to sleep. Turning off only some of the room's lights keeps it on hold until it is empty. The `HELD_ROOMS` variable lists the rooms on hold.

**Turning the lights off on the way out.** For the **Manual Off Delay** (10 s) after a light is turned off by hand, nothing turns that room's lights back on, so the motion sensor catching you in the doorway doesn't bring them back. If you then walk out of the room with every light in it off, the driver treats that visit as over: the hold ends, and your next visit lights the room as usual. In a room set to **Stay dark until empty**, if you turn the lights off and stay, it stays dark until the room is empty. 0 turns all of this off: a room turned dark by hand stays dark until it is empty.

**Rules it always keeps:**

- Never turns lights off in a room with motion in the last 60 seconds.
- **Night mode** rooms (bedrooms, unless set on the room's panel): at night (the Night and Late bands) only the dim path light, no automatic on; and lights a person turned on are never turned off at a vacancy.
- **Only after dark** rooms (outside rooms, unless set): nothing is turned on between sunrise and sunset, worked out from the **Latitude** and **Longitude** properties (without them, the evening to early-morning bands count as dark).
- Each room's **Automation**: Full, Off only (turns lights off, never on), On only (turns lights on, never off) or None.
- At most one command per light every 2 seconds, so a flickering sensor can't flicker the lights.
- If the learned model can't be read at start-up, Auto mode only records and touches no lights, and Status says so, until Relearn from history or Forget all learning gives it a model again.
- Rooms with automatic control off, Manual only rooms, and lights marked as switched by the home's own programming are never touched.

**Pause** stops all switching for the whole home (for a party or a cleaner), for a time or until resumed, while learning goes on. Pause it from the Overview on the Insights tab, the Pause automation and Resume automation actions in Composer, or the Pause Automation, Resume Automation and Toggle Pause commands in programming. It fires Automation Paused and Automation Resumed, and a timed pause resumes by itself. The Automation property and the `AUTOMATION_PAUSED` variable show it.

Lights the driver switches are tagged as its own, so they aren't learned as a person's. A light it turned on that people leave on still counts as wanted; one a person turns off within 2 minutes counts as not wanted, so a room it lights wrongly stops being lit in time.

### Light ahead, room by room

Each room has a **Light ahead** slider on its panel on the Setup tab. It sets how sure the driver must be that someone is heading for that room before lighting it:

| Slider | Lights the room ahead when |
| --- | --- |
| Far left (0) | Never: only once someone is in the room |
| 25 | 78% or more of walks from the room next door come here |
| 50 | 55% or more |
| 75 | 33% or more |
| Far right (100) | 10% or more: whenever they might be heading here |

Further right lights more rooms that nobody then walks into (they go off again once people go another way); further left keeps a room dark until someone is in it. A room left on the home's setting uses Prediction Confidence (60%, about 44 on the slider). The room's panel also has its **Automation**, **Vacancy applies to all lights**, **Night mode**, **Turned dark by hand** and **Only after dark** settings. Up to three rooms are lit ahead at once. Moves are only predicted once 10 or more have been seen from that room at that time of day.

The Shadow report's **Rooms lit ahead, walked into** tile shows how often a room lit ahead was then used: if it is low, move the sliders of the rooms in the Latest decisions list marked **unused** to the left.

## Programming

| | |
| --- | --- |
| Events | Mode Changed, Automation Paused, Automation Resumed, Home Occupied, Home Vacant, Learning Ready, Override Detected (a room put on hold), New Device Found, Device Ready, and for each room `<Room> Occupied` and `<Room> Vacant` |
| Variables | `MODE`, `HOME_OCCUPIED`, `OCCUPIED_ROOMS`, `LAST_ROOM`, `LEARNING_PROGRESS`, `NEW_DEVICES`, `PREDICTED_ROOM` (Shadow and Auto modes), `PREDICTION_SCORE` (last 7 days), `AV_ON_ROOMS` (the rooms whose audio or video is on), `CONTROL_ENABLED`, `CONTROL_OFF_ROOMS`, `LAST_CONTROL_ROOM`, `AUTOMATION_PAUSED`, `HELD_ROOMS`, and `<Room> Occupied` and `<Room> Automatic Control` for each room |
| Conditionals | Mode is, Someone is home, Learning progress, Prediction score, Automatic control is on, Automation is paused |
| Commands | Set Mode, Pause Automation (Minutes; empty = until resumed), Resume Automation, Toggle Pause, Forget Room Learning (room name), Forget All Learning (Confirm = FORGET), Relearn From History |

Room events keep their ids when a room is renamed. Deleting a room deletes its events, and the programming that uses them.

## Properties

| Property | What it shows |
| --- | --- |
| Lights, Motion Sensors, Contact Sensors | Devices to add to the ones the driver finds by itself. |
| Devices | How many lights and sensors were found, and how many are placed. |
| Status | What the driver is doing. |
| Setup Checks | Ready for Record, or how many problems are left. |
| Floorplan Saved, Settings Saved | When each was last saved, or why it couldn't be read. |
| Mode | Setup (nothing recorded), Record, Shadow or Auto. |
| Prediction Confidence (%) | How sure it must be to predict; also the Light ahead setting of rooms whose slider is left on the home's setting. |
| Path Level (Day), Path Level (Evening), Path Level (Night) | How bright rooms ahead are lit at each time of day (0 = not lit ahead then; daytime is 0 by default). |
| Path Timeout (s) | How long a room lit ahead waits for someone before its lights go off again (45). |
| Path Lights on Switches | Whether lights that are only on or off are lit ahead too (No). |
| Ramp Time (s) | How long the driver's changes take (2). |
| Turn Off Empty Rooms, Warning Time (s) | Auto mode: turn off the lights it turned on once a room empties, after dimming them for this long (20; 0 = straight off). |
| Hold Time (min) | How long a room stays on hold after a light is changed by hand (30), or until it is empty. |
| Manual Off Delay (s) | Auto mode: after a light is turned off by hand, how long motion in its room can't turn lights back on (10; 0 = off). Walking out of the dark room ends the visit, so the next one lights it. |
| Automation | Running, or paused (and until when). |
| Latitude, Longitude | The home's location, for sunrise and sunset (Only after dark rooms). |
| Prediction Score | The share of predictions right over the last 7 days. |
| Learning Fade (days) | Counts lose half their weight in this many days. |
| Learning Progress, Recording Since, Events Logged Today, Model Saved | How learning is going (updated at most once a minute). |
| Feedback | Auto mode's actions in the last 7 days, how many are scored and how many right, and when the list was last saved (or why it couldn't be read). |
| Touchscreen Feedback | Whether the Feedback page may be scored from touchscreens and the app (Allowed). Composer's Feedback tab always can. |
| Debug Level | How much goes into the Lua log. |
| Driver Version | This driver's version. |

Actions: **Look for devices again**, **Write the setup checks to the Lua log**, **Relearn from history**.

## Look

The pages use a frosted-glass look over a softly lit background (Night glass), dark by default with a light/dark switch on every page. Adding `look=flat` to a page's address shows the plain look instead, if a screen struggles with the blur. On touchscreens and in the app the pages have no blur at all (their web views draw it with coloured streaks): the panels get a more solid tint instead. Composer's tabs keep the frosting.

## The Feedback tab

The **Feedback** tab lists what Auto mode has done lately, newest first: rooms lit ahead, lights on as someone came in, rooms dimmed and turned off once empty, lights put back when someone moved during the warning, and rooms left alone after a change by hand. The last 120 are kept. Score each one: **Right**, or what was wrong (**Too early**, **Too late**, **Wrong room**, **Not needed**, **Too bright**, **Too dim** and so on, depending on the action), with a note if you like. Where what happened next says how an action went, the driver adds its own guess ("Looks like: wrong room, they went somewhere else"); **Agree** scores it so. **Report a miss** records something Auto mode didn't do.

The summary on the right covers the last 7 days: the share right, how many are still to score, the most common problems, and **Worth trying** when the same problem comes up twice or more in a room. Scores don't change what the driver does by themselves: they show which settings or sensors to look at. They are saved as the settings are, and go into the backup.

The **Intelligent Occupancy Feedback** driver puts the same page on a button on touchscreens and in the app. Its icon has a red dot while actions from the last day are still to score. **Touchscreen Feedback** decides whether it may score.

## The Floorplan tab

The **Floorplan** tab shows the plan locked, as the Floorplan button does, for trying it out in Composer. From here everything is allowed: unlock it to switch lights, turn a room's audio and video off, or turn a room's automatic control on or off.

## The Floorplan button

Add the **Intelligent Occupancy Floorplan** driver for a button on touchscreens and in the app that opens the floorplan, locked (nothing on it can be changed). It has its own show / hide buttons, the background picture and its opacity, light and dark, and, where its **Light Switching** and **Room Off** properties allow it: tap a light to switch it, or tap a room's lit TV or speaker to turn the room off (after a confirmation). A lock at the top stops taps switching anything until it's unlocked. See that driver's Documentation tab.

## Navigator

The driver's own button shows the plan with lights, sensors and each room's TV and speaker live, on touchscreens and in the app (also away from home). Nothing can be changed from there.

## How settings are kept

The floorplan and settings are each saved twice: in the project and as a file on the controller. At start-up the newer copy that can be read is used. If neither can be read, the driver says so in Floorplan Saved or Settings Saved and does not overwrite them until you save. The floorplan from before the last save is kept for Undo last save.

## Not done yet

- Feedback scores are for people to act on: the driver doesn't yet change its own settings from them.
- The Live page.
- The driver's own web server for a plain browser (port 14741).
