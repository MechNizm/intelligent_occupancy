# Intelligent Occupancy Floorplan

Copyright 2026 MechNizm Creative Studios.

A button for touchscreens and the Control4 app that opens the Intelligent Occupancy floorplan, locked: nothing on the plan can be moved or changed. It shows each light, sensor, room's TV and speaker and automatic control live, and lets you switch lights and turn a room's audio and video off by touch. It works at home and away from home.

## Setting it up

1. Add the driver to the project, and add its button to the favourites if you like.
2. In **Main Driver**, choose the Intelligent Occupancy driver.
3. **Start Floor**: the floor it opens on (the list fills in once the main driver has answered).
4. **Light Switching**, **Room Off** and **Room Control**: whether this button may switch lights, turn rooms off, and turn rooms' automatic control on and off. Set them to **Not allowed** for a view-only button.
5. **Switching At Start**: **Locked** (taps don't switch anything until the lock is tapped) or **Unlocked**, until the lock is first used; after that the page opens as it was left.
6. **Theme**: the page's light or dark look; **Driver default** uses the main driver's choice. The viewer can change it with the button at the top.

## On the page

- The plan takes the screen; **floors**, the lights and AV counts, the lock, **View** and light / dark are in a column on the right (in portrait, a band along the top).
- **Locked / Control on**: tap to lock or unlock switching. Locked, a tap on a light or a room only says what it is. The lock is kept with this button's view, so the page opens locked or unlocked as it was left, on every screen showing the button.
- Unlocked, **tap a light** to turn it on or off (on goes to the light's usual on level).
- **Tap a room's tick** (its automatic control badge) to turn its automatic control off, or on again (the main driver's Touchscreen Control property can switch this off for every touchscreen).
- **Tap a room's TV or speaker** while it's lit (its audio or video is on): you're asked to confirm, then the room is turned off, as Room Off does on a touchscreen.
- **View** (its settings open in the column, under the button): show or hide room names, doors, lights, sensors, the rooms' TVs and speakers, and automatic control (the arrows beside Lights and Sensors choose the device and its name, the device only, or its name only); **Icon size** (60% to 200%) for the lights, sensors, TVs and speakers and control badges, and their names; turn the floor's background picture on or off and set how see-through it is (**As drawn** puts back the plan's own setting). These choices are kept in the main driver for this button, so every screen showing it looks the same.
- The light / dark button switches the look.

## If the page says "The driver didn't answer in time"

If the column says **View only: this page isn't linked to its Floorplan button yet**, the lock is missing because the Intelligent Occupancy driver can't tell which Floorplan button the page belongs to: check this driver's Main Driver and Status, and with more than one Floorplan button, open the page from its own button.

1. Check **Main Driver** is set to the Intelligent Occupancy driver, and **Status** says Connected.
2. Look at **Page Requests**: requests arriving but not answered means the Intelligent Occupancy driver isn't replying (set its Debug Level to Debug and look in its Lua output for "Page request"); none arriving means the page's requests aren't reaching this driver.
3. Set this driver's **Debug Level** to Debug: its Lua output shows each request it passes on.

## The icon

The floorplan picture; grey when the main driver hasn't answered for 30 seconds (check Main Driver).

## Properties

| Property | What it does |
| --- | --- |
| Main Driver | The Intelligent Occupancy driver |
| Start Floor | The floor it opens on |
| Light Switching | Allowed: tapping a light switches it (when unlocked). Not allowed: view only |
| Room Off | Allowed: tapping a lit TV or speaker turns the room off (when unlocked, after a confirmation). Not allowed: view only |
| Room Control | Allowed: tapping a room's tick turns its automatic control on or off (when unlocked). Not allowed: view only |
| Switching At Start | Locked or Unlocked when the page opens, until the lock is first used (then it opens as it was left) |
| Theme | Driver default, Dark or Light |
| Status | Connected, or why not |
| Page Requests | How many of the page's requests arrived here, were passed on to the Intelligent Occupancy driver and were answered (for finding out why a page doesn't load) |
| Debug Level | Off, or Debug (prints to the Lua output) |
| Driver Version | This driver's version |
