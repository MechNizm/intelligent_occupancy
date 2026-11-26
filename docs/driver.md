# Intelligent Occupancy

Version 0.1 (phase 1 of the plan). Copyright MechNizm Creative Studios.

Intelligent Occupancy learns how a household moves through the home and, in later versions, lights the way ahead and turns lights off in empty rooms. This version is the start: you draw the home, place every light and motion sensor on it, and check that each one reports. **It never sends a command to a light.**

## Getting started

1. Add the driver to the project.
2. Open the driver's **Setup** tab. The driver looks for the project's lights and motion sensors by itself. If one is missing, add it to the **Lights** or **Motion Sensors** property, and it appears on the Setup tab.
3. On the **Floorplan**, start from a picture of the plan, or draw it:
    - **From a picture:** press **Add a floorplan picture** (or Add picture on the Floor panel). Use **Set the scale**: click both ends of a wall you know the length of and type its length. Then press **Find rooms**: the driver traces the rooms and doorways in the picture and adds them as ordinary rooms, which you then name, reshape or delete. Undo takes them all away again.
    - **By hand:** **Room** drags out a rectangle, **Room shape** places corners one click at a time.
    - Name each room and choose its type. **Split room** (on a selected room) cuts a room in two along a line and puts an archway between the halves, for an open-plan area or an archway the picture joined up.
4. Add the doors, archways and stairs between rooms with **Door or stairs**: click on the wall between two rooms. A click on a room's edge with no room beside it makes stairs; choose the room they lead to on the right.
5. Drag each light and motion sensor from the **Devices** list onto the plan, or press **Place** and click where it is. Set each sensor's range (and its field of view, if it only looks one way); the rooms it covers are worked out from that.
6. Walk around the home. Each sensor lights up on the plan when it sees you, and lights glow at their level.
7. Press **Save**. The **Checks** page says when the plan is ready for Record mode.

## The Setup tab

| Page | What it's for |
| --- | --- |
| Floorplan | Draw floors, rooms, openings; place lights and sensors; see them live. Ctrl+Z undoes, Ctrl+S saves. |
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

## Properties

| Property | What it shows |
| --- | --- |
| Lights, Motion Sensors | Devices to add to the ones the driver finds by itself. |
| Devices | How many lights and sensors were found, and how many are placed. |
| Status | What the driver is doing. |
| Setup Checks | Ready for Record, or how many problems are left. |
| Floorplan Saved, Settings Saved | When each was last saved, or why it couldn't be read. |
| Debug Level | How much goes into the Lua log. |
| Driver Version | This driver's version. |

Actions: **Look for devices again**, **Write the setup checks to the Lua log**.

## Navigator

The driver's own button shows the plan with lights and sensors live, on touchscreens and in the app (also away from home). Nothing can be changed from there.

## How settings are kept

The floorplan and settings are each saved twice: in the project and as a file on the controller. At start-up the newer copy that can be read is used. If neither can be read, the driver says so in Floorplan Saved or Settings Saved and does not overwrite them until you save. The floorplan from before the last save is kept for Undo last save.

## Not done yet

- Record mode, Shadow mode and Auto mode (phases 2 to 4).
- Mode, Pause, events, variables, conditionals and commands for programming.
- The Live and Insights pages, and a separate button driver.
- The driver's own web server for a plain browser (port 14741).
