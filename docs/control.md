# Intelligent Occupancy Control

Copyright 2026 MechNizm Creative Studios.

A toggle button for touchscreens and the Control4 app: each press turns the Intelligent Occupancy driver's automatic control on or off for one room, or for the whole home. It opens no page. Its icon shows the state. It works at home and away from home.

## Setting it up

1. Add the driver to the project (in the room whose touchscreens should show it), and add its button to the room's or the home screen's favourites if you like.
2. In **Main Driver**, choose the Intelligent Occupancy driver.
3. **Show**: the room this button switches, or **Whole home**. The list fills in once the main driver has answered (**Status** says how many rooms it was given; close and open the driver's properties again to see them). If the rooms don't appear, type the room's name in **Room Name** instead: it wins over Show while it isn't empty.

Add one of these drivers for each button you want: for example one for the whole home, and one in each bedroom for that bedroom.

## A press

- A room's button turns that room's automatic control off when it's on, and on when it's off.
- The whole home's button turns the whole home off or on (each room keeps its own setting).
- A double tap counts as one press.
- The main driver's **Touchscreen Control** property set to **Not allowed** stops presses changing anything. A button can't ask for a PIN, so the **Touchscreen PIN** doesn't apply to it.

## The icon

**Icon Style** picks one of two looks:

- **Glass switch**: a roof over a switch on a dark glass tile.
- **Ring**: a ring round a house, with a dot in the middle.

Both show the same states:

- **On** (a green switch, or a full blue-to-amber ring with a green dot): control is on, for its room or every room.
- **Some rooms off** (switch in the middle in amber, or a part ring with an amber dot): the whole home is on, but some rooms are off (whole-home buttons only).
- **Off** (switch to the left with a red edge, or an empty ring with a red dot at the top): control is off.
- **Grey and dashed**: the main driver hasn't answered for 30 seconds (check Main Driver). The button asks again after 5, 15, 30, 60, 120 and 300 seconds, then every 10 minutes.

## Keypad buttons

The driver has three keypad connections, like the main driver's: **Enable automatic control**, **Disable automatic control** and **Toggle automatic control**. In Composer's Connections, bind a keypad button to one of them. It switches the same room as the button (or the whole home).

- **Enable** is lit while control is on; **Disable** is lit while it's off.
- **Toggle** shows the Enabled colour while on and the Disabled colour while off. For a room that is on but held off by the whole home, it shows the Whole Home Off colour.
- The colours are the main driver's LED colour properties.
- Keypads aren't touchscreens: **Touchscreen Control** doesn't stop them (the same as the main driver's own keypad connections).

## Properties and actions

| Property | What it does |
| --- | --- |
| Main Driver | The Intelligent Occupancy driver |
| Show | The room this button switches, or Whole home |
| Room Name | A room's name typed in, instead of choosing it in Show (empty: Show is used) |
| Icon Style | Glass switch or Ring |
| Status | What it switches and whether it's on, with how many rooms the Show list was given; or why it can't |
| Debug Level | Off, or Debug (prints to the Lua output) |
| Driver Version | This driver's version |

Actions: **Toggle** (the same as a press) and **Register with the main driver again**.
