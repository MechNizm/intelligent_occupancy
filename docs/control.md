# Intelligent Occupancy Control

Copyright 2026 MechNizm Creative Studios.

A button for touchscreens and the Control4 app that turns the Intelligent Occupancy driver's automatic control on and off, for the whole home and for each room. It works at home and away from home.

## Setting it up

1. Add the driver to the project (in the room whose touchscreens should show it), and add its button to the room's or the home screen's favourites if you like.
2. In **Main Driver**, choose the Intelligent Occupancy driver.
3. **Show**: **Whole home** opens a page with the whole-home switch and a switch for every room. Choose a room to open just that room (and the whole-home switch). The list fills in once the main driver has answered.
4. **Theme**: the page's light or dark look; **Driver default** uses the main driver's choice.

Add one of these drivers for each button you want: for example one for the whole home, and one in each bedroom showing that bedroom.

## The icon

- **Green switch**: control is on (for its room, or every room).
- **Amber switch**: the whole home is on, but some rooms are off (whole-home buttons only).
- **Red switch**: control is off.
- **Grey switch**: the main driver hasn't answered for 30 seconds (check Main Driver). The button asks again every 10 minutes.

## Who can change it

The main driver's **Touchscreen Control** property allows or blocks changes from touchscreens and the app (the page shows **View only** when blocked). **Touchscreen PIN** asks for a PIN before each change; leave it empty for none.

## Properties

| Property | What it does |
| --- | --- |
| Main Driver | The Intelligent Occupancy driver |
| Show | Whole home, or one room |
| Theme | Driver default, Dark or Light |
| Status | What the icon shows, or why it can't |
| Debug Level | Off, or Debug (prints to the Lua output) |
| Driver Version | This driver's version |
