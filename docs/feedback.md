# Intelligent Occupancy Feedback

Copyright 2026 MechNizm Creative Studios.

A button for touchscreens and the Control4 app that opens the **Feedback** page. The page lists the last things the Intelligent Occupancy driver did in Auto mode, and lets you score each one, so you can tell it when it got something wrong. The same page is the **Feedback** tab of the main driver in Composer. It works at home and away from home.

## Setting it up

1. Add the driver to the project, in the room whose touchscreens should show it. Add its button to the favourites if you like.
2. In **Main Driver**, choose the Intelligent Occupancy driver.
3. **Theme**: Dark, Light, or the driver's default.

## What's listed

Actions appear once the main driver is in **Auto** mode, newest first (the last 120 are kept):

- **Lit ahead**: a room lit before someone got there, and where they were expected from.
- **Lights on**: a room's lights as someone came in.
- **Turned off, lit ahead**: a room lit ahead that nobody reached, or where they went somewhere else.
- **Dimmed**: an empty room dimmed as a warning before turning off.
- **Turned off**: an empty room's lights.
- **Back on**: someone moved during the warning, so the lights were put back.
- **Left alone**: a light was changed by hand, so the room is on hold.

Each shows the time, the time band, and the lights with the levels set.

## Scoring

Tap what fits: **Right**, or what was wrong with it: **Too early**, **Too late**, **Wrong room**, **Not needed**, **Too bright**, **Too dim**, **Wrong lights**, **Should have stayed on**, and so on. The choices depend on the action. Tap a choice again to clear it. **Add a note** says more in your own words.

Where what happened next says how an action went, the driver adds its own guess, for example "Looks like: wrong room (they went somewhere else)". Tap **Agree** to score it so.

**Report a miss** records something Auto mode didn't do: lights that didn't come on, came on late, didn't go off, or went off with someone there.

## The summary

For the last 7 days: the share of scored actions that were right, how many are scored and still to score, and the most common problems. **Worth trying** appears when the same problem is scored twice or more in a room, with the setting to change.

Scores don't change how the driver behaves on their own: they show where the settings or the sensors need looking at. They are saved with the driver (as its settings are) and go into the backup.

## The icon

- **Speech bubble with a star**: connected.
- **With a red dot**: there are actions from the last day still to score.
- **Grey**: the main driver hasn't answered for 30 seconds (check Main Driver).

## Who can score

The main driver's **Touchscreen Feedback** property: **Not allowed** makes the page view only on touchscreens and in the app. Composer's Feedback tab can always score.

## Properties and actions

| Property | What it does |
| --- | --- |
| Main Driver | The Intelligent Occupancy driver |
| Theme | Driver default, Dark or Light |
| Status | Whether it's connected |
| Page Requests | How many of the page's requests were passed on and answered |
| Debug Level | Off, or Debug (prints to the Lua output) |
| Driver Version | This driver's version |

Action: **Register with the main driver again**.
