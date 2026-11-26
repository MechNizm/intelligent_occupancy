# Intelligent Occupancy

Version 0.2 (phases 1 and 2 of the plan). Copyright MechNizm Creative Studios.

Intelligent Occupancy learns how a household moves through the home and, in later versions, lights the way ahead and turns lights off in empty rooms. In this version you draw the home, place every light and motion sensor on it, and then switch to **Record** mode: the driver watches motion and light changes and learns which rooms people move between, which lights they use, and how long rooms stay occupied. **It never sends a command to a light.**

## Getting started

1. Add the driver to the project.
2. Open the driver's **Setup** tab. The driver looks for the project's lights and motion sensors by itself. If one is missing, add it to the **Lights** or **Motion Sensors** property, and it appears on the Setup tab.
3. On the **Floorplan**, start from a picture of the plan, or draw it:
    - **From a picture:** press **Add a floorplan picture** on the card an empty floor shows (or Add picture on the Floor panel). **Draw it myself** closes the card; the **Picture** button above the plan opens it again to replace, rescale or remove the picture, or find the rooms again. Use **Set the scale**: click both ends of a wall you know the length of (or drag from one end to the other) and type its length. Then press **Find rooms**: the driver traces the rooms and doorways in the picture and adds them as ordinary rooms, which you then name, reshape or delete. Undo takes them all away again.
    - **By hand:** **Room** drags out a rectangle, **Room shape** places corners one click at a time.
    - Name each room and choose its type. **Split room** (on a selected room) cuts a room in two along a line and puts an archway between the halves, for an open-plan area or an archway the picture joined up.
4. Add the doors, archways and stairs between rooms with **Door or stairs**: click on the wall between two rooms. A click on a room's edge with no room beside it makes stairs; choose the room they lead to on the right. Doors are drawn as on a plan (jambs, the open leaf and its swing); set each one's width, and use **Flip swing** and **Swap hinge** to match the real door.
5. Drag each light and motion sensor from the **Devices** list onto the plan, or press **Place** and click where it is. Set each sensor's range (and its field of view, if it only looks one way); the rooms it covers are worked out from that.
6. Walk around the home. Each sensor lights up on the plan when it sees you, and lights glow at their level.
7. Press **Save**. The **Checks** page says when the plan is ready for Record mode.
8. On the **Insights** tab, set Mode to **Record** (or use the Mode property). Leave it recording for two to four weeks of normal living.

## The Setup tab

| Page | What it's for |
| --- | --- |
| Floorplan | Draw floors, rooms, openings; place lights and sensors; see them live. Hover over a tool to see what it does. To remove a room's corner, double-click it, or click it and press Delete (or Remove corner on the right). Ctrl+Z undoes, Ctrl+S saves. |
| Rooms | Every room with its lights, sensors and openings. Manual only and Not connected are set here or on the plan. |
| Devices | What the driver found, the variables it watches, and where each device is on the plan. |
| Checks | What must be right before Record mode can start. |
| Settings | Snap to the grid, Debug level. |
| Backup | Download or restore a backup (floorplan, pictures, settings); go back to the save before the last one. |

A background picture (a photo or export of the real plan) can be added to each floor. It is shrunk to 1600 pixels and saved on the controller.

**Find rooms** works best on a plain plan with dark walls. Its settings: **Widest doorway to close** (0.8 m): gaps up to this wide are doorways; wider openings join rooms together (split them afterwards), and a hall narrower than this is lost. **Ignore thin lines** drops furniture, dimensions and hatching drawn in thin lines. **Square up corners** makes walls within 12 degrees of level or upright exactly so.

## Checks before Record

- Every room with a light has a motion sensor covering it, or is marked **Manual only**.
- Every placed device is still in the project, and every placed sensor has reported.
- All rooms are joined by doors, archways or stairs, unless a room is marked **Not connected**.
- Warnings (not problems): a sensor that covers no room, a light outside any room, a room with no openings.

## Record mode and the Insights tab

While recording, every motion and light change is written to an event log (one file a day, kept 30 days) and learned from. Each light change is tagged with who made it: **a person**, **a scene** (another light changed within 1.5 s), **no one about** (no motion anywhere for 3 minutes: a timer or the app from away), or later **this driver**. Only changes by a person count as what people want.

What is learned, separately for each time of day (six bands, weekdays and weekends):

- **Routes**: which room people go to next, from the last room and from the last two rooms.
- **Lights**: in each room, which lights people turn on and how bright. A light is linked once it was turned on in 70% of 8 or more visits.
- **Vacancy**: how long a still room counts as occupied, from how long people sit still there (between 2 and 30 minutes by default).

Counts fade by half every 30 days (Learning Fade), so a new routine takes over in a few weeks. Each light and sensor has its own learning state (Learning, then Ready), so devices added later join a home that is already learned.

| Insights page | What it shows |
| --- | --- |
| Overview | Mode, learning progress, who is where now |
| Rooms | Visits, linked lights and vacancy times for a time of day; Forget a room |
| Routes | Moves between rooms for a time of day |
| Devices | Each device's learning state |
| Event log | The latest events and who changed each light |
| Learning settings | Fade, vacancy limits, times of day; Relearn from history; Forget everything |

**Relearn from history** rebuilds everything learned from the event log, with the floorplan and settings as they are now. The learned model is saved every 10 minutes, in the project and as a file; an unreadable copy is never saved over.

## Programming

| | |
| --- | --- |
| Events | Mode Changed, Home Occupied, Home Vacant, Learning Ready, New Device Found, Device Ready, and for each room `<Room> Occupied` and `<Room> Vacant` (Automation Paused, Automation Resumed and Override Detected arrive with Auto mode) |
| Variables | `MODE`, `HOME_OCCUPIED`, `OCCUPIED_ROOMS`, `LAST_ROOM`, `LEARNING_PROGRESS`, `NEW_DEVICES`, and `<Room> Occupied` for each room |
| Conditionals | Mode is, Someone is home, Learning progress |
| Commands | Set Mode, Forget Room Learning (room name), Forget All Learning (Confirm = FORGET), Relearn From History |

Room events keep their ids when a room is renamed. Deleting a room deletes its events, and the programming that uses them.

## Properties

| Property | What it shows |
| --- | --- |
| Lights, Motion Sensors | Devices to add to the ones the driver finds by itself. |
| Devices | How many lights and sensors were found, and how many are placed. |
| Status | What the driver is doing. |
| Setup Checks | Ready for Record, or how many problems are left. |
| Floorplan Saved, Settings Saved | When each was last saved, or why it couldn't be read. |
| Mode | Setup (nothing recorded) or Record. |
| Learning Fade (days) | Counts lose half their weight in this many days. |
| Learning Progress, Recording Since, Events Logged Today, Model Saved | How learning is going (updated at most once a minute). |
| Debug Level | How much goes into the Lua log. |
| Driver Version | This driver's version. |

Actions: **Look for devices again**, **Write the setup checks to the Lua log**, **Relearn from history**.

## Look

The pages use a frosted-glass look over a softly lit background (Night glass), dark by default with a light/dark switch on every page. Adding `look=flat` to a page's address shows the plain look instead, if a screen struggles with the blur.

## Navigator

The driver's own button shows the plan with lights and sensors live, on touchscreens and in the app (also away from home). Nothing can be changed from there.

## How settings are kept

The floorplan and settings are each saved twice: in the project and as a file on the controller. At start-up the newer copy that can be read is used. If neither can be read, the driver says so in Floorplan Saved or Settings Saved and does not overwrite them until you save. The floorplan from before the last save is kept for Undo last save.

## Not done yet

- Shadow mode and Auto mode (phases 3 and 4): predictions, path lighting, vacancy shut-off, Pause.
- The Live page, and a separate button driver.
- The driver's own web server for a plain browser (port 14741).
