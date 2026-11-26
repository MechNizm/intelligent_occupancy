# Control4 driver notes: lessons from the FoxESS H3 project

Use these notes when starting a new Control4 DriverWorks driver for whole-home monitoring. To have Claude read them automatically, save the file as `CLAUDE.md` in the new repository. They come from building the FoxESS H3 Smart drivers: a main driver, three Navigator button drivers, and React pages for Settings, History and Dashboard. Each item below was learned on a real controller, so treat them as rules unless a test on a controller proves otherwise.

Reference repository: `battery-c4` (formerly `foxess-c4`). Copy `build/`, `tests/c4mock.lua`, `tests/run.js`, `lib/c4io.lua`, `lib/json.lua`, `lib/pagelink.lua`, `lib/http.lua` and `web/shared/` as a starting template.

---

## 1. Working with me (the user)

- Driver creator and copyright: **MechNizm Creative Studios** (`Copyright <year> MechNizm Creative Studios`).
- After each change: build, then send me the `.c4z` files. Commit locally with a version bump. **Push only when I ask.**
- Write in plain language. Name Composer properties, tabs and buttons the way I'll see them.
- I test on a real controller, T-series touchscreens, and the iOS/Android app. Reports come as screenshots, diagnostics JSON and Lua log lines.
- Act on clear requests; don't ask permission for obvious steps. Keep a written spec (a Claude Doc) up to date when I ask.
- Pages use dark mode by default and the font `system-ui, -apple-system, "Segoe UI", sans-serif`. Code and numbers in monospace are fine.

## 2. Packaging a .c4z (this fixed "Unable to find/parse config data file")

**Symptom:** the driver was fine in Composer's driver list. Once added to a project, it showed "INFO: Unable to find/parse config data file" and no version in Manage Drivers, so it couldn't be updated.

**What fixed it** (all together, v0.1.54):
- `driver.xml` is the **first** entry in the zip and `driver.lua` the second. Zip with `zip -X -D` so there are **no directory entries**:
  ```js
  execFileSync("zip", ["-X","-D","-q", out, "driver.xml", "driver.lua"], { cwd: dir });
  execFileSync("zip", ["-r","-X","-D","-q", out, ".", "-x", "driver.xml", "driver.lua"], { cwd: dir });
  ```
- **No `<?xml ...?>` declaration** in driver.xml.
- driver.xml is **pure ASCII**: write any non-ASCII character as `&#NNN;`.
- Headers follow Control4's own drivers, in this order: copyright, manufacturer, name, model, creator, created, modified, version, control (`lua_gen`), controlmethod, driver (`DriverWorks`), `minimum_os_version` 3.0.0.
- Dates are `MM/DD/YYYY HH:MM AM`. `<version>` is an integer: major × 100000 + minor × 1000 + patch, e.g. 0.1.108 becomes 1108 (from 0.1.108; before that 0.1.61 was 161, which stopped working once the patch passed 99). Keep one version number everywhere: package.json is stamped into driver.xml, the `Driver Version` property and `DRIVER_VERSION`.
- Documentation: `<documentation file="www/documentation.html"/>`. **HTML is fine; RTF is not needed.** I tried RTF and reverted it. Build the HTML from Markdown.
- Generate driver.xml from one JS description (`build/driverxml.js`) so properties, commands, events and conditionals always match driver.lua.
- When adding events, **append them** so existing event ids don't change, because programming refers to events by id.
- `C4:DeleteEvent` deletes the event's programming too. Never delete and re-add dynamic events to "refresh" them: add only the new ones, delete only the ones that are really gone, give each its own stable id (not its place in a list), and remember the ids added (persist) so a restart adds the same ones again.

The official XML reference is github.com/snap-one/docs-driverworks-xml (public; clone it if needed).

## 3. Web pages: Composer tabs, touchscreens, the app

There are three ways a page gets opened, and each behaves differently:

1. **Composer Pro tabs.** Use `<tabs><tab file="settings.html" name="Settings"/></tabs>` in `<config>`. The page is the driver's `www/settings.html`, opened as `https://<controller>/driver/<name>/settings.html?apihost=&driverid=&apitoken=`.
   - The page talks to the driver through the controller REST API. It sends `POST /api/v1/items/<driverid>/commands` (command `XXX_API {ID, METHOD, PATH, BODY, SIZE}`) and reads the reply from a hidden variable (`GET /api/v1/items/<id>/variables?varnames=...`).
   - Reply text is ASCII-only JSON (non-ASCII escaped as `\uXXXX`), sent down in pieces of 6000 characters with header `id|offset|total|length|text`. The page asks for smaller pieces if one comes back cut short.
   - Use **separate reply variables** (`_1` to `_8`) so pages open at the same time don't overwrite each other's replies.
   - Retry each REST call on its own and retry whole requests up to 4 times. Don't retry when access is refused.
   - Uploads over 4 KB go up in 4 KB chunks; if a chunk goes missing, the driver replies with `resend_from`.
   - See `lib/pagelink.lua`.
   - Composer's tab browser **doesn't keep localStorage** between visits. Save viewer preferences, such as the theme, in the driver (`/api/prefs`).
2. **Touchscreens and the app (Navigator web view): use the Navigator bridge.** Confirmed on a controller in the Energy Dashboard driver 0.1.139: it works on touchscreens and in the app, at home and **away from home**. A `controller://driver/<name>/page.html` page gets no REST token, but Navigator gives it a global `C4` object:
   - The page calls `C4.subscribeToDataToUi(true)` once, then sends `C4.sendCommand("XXX_API", JSON.stringify({ DATA: base64(JSON) }), false, false)`. The JSON holds the same fields as the Composer path (`ID, METHOD, PATH, BODY, SIZE` / `OFFSET`, plus `PIN`).
   - The command arrives at the **button driver whose web view it is** (`ReceivedFromProxy` on 5001). The button driver relays it to the main driver with `REPLY_TO`, and passes the reply back with `C4:SendDataToUI("XXX_API_REPLY", { PIECE = base64(piece) })`. For the main driver's own button, it answers with `SendDataToUI` itself.
   - The page receives it in `window.onDataToUi(json)` as `{devicecommand:{params:{param:[{name:"PIECE", value:{static:"<base64>"}}]}}}`. `param` can be an array, an object of params or a single param, so handle all three.
   - Every page of that button gets every reply, so match pieces by request id. Reuse the `id|offset|total|length|text` pieces (we start at 4000 characters and halve them if a piece arrives cut short).
   - Requests through the bridge are **touchscreen requests, not Composer**: apply the same permission and PIN rules as the web port.
   - base64 in Lua needs no bit library (plain arithmetic), so it runs on the controller's Lua 5.1. In the page, use `btoa(unescape(encodeURIComponent(s)))` for UTF-8.
   - The button's web view URL is then just `controller://driver/<main driver>/page.html?...`. That's how Control4 web view drivers do it (we learned it from a third-party scheduler driver).
   - The driver's **own plain-HTTP server** (`C4:CreateServer`) on a port property is now only a fallback: for a plain browser, and for a page that gets no answer through the bridge. A touchscreen opening the https copy (`https://<controller>/driver/...`) can redirect itself to that port; the phone app can't (it has no host name). Only call `/api/*` on the page's own address when the driver served it; without that check, the https copy crashed with "Cannot read properties of null".
3. **A plain browser** on the LAN, using the same HTTP port.

**Ports to avoid**
- 8080/8081 (common).
- 28754 and nearby (the communication server's intercom range).
- 5020 (Director).

We used **14731** for the web server and **14732** for the Modbus gateway, both below 16384. When changing a default port, move installs still on the old default **once**, and keep any port the user chose by hand.

**Touchscreen size:** a T-series landscape web view is about **960×528 CSS px**. Test layouts at that size with Playwright. Kiosk landscape layouts must fit with no scrolling, so use clamp() and vh.

## 4. Button drivers (uibutton proxy) that open a page or show a live icon

- Use `<proxy proxybindingid="5001" ...>uibutton</proxy>`, a UIBUTTON connection 5001, and `<web_view_url proxybindingid="5001">` in `<capabilities>`. Such a button can be added to Favorites on the home screen.
- Set the web view URL the way Control4's WebView driver does: `C4:SendToProxy(5001, "URL_CHANGED", { url = url })` with no NOTIFY. Send it at start-up and **again 3 s later**, because the proxy isn't ready straight away.
- Dynamic icons: draw every state ahead of time as driver.xml display-icon states (e.g. `b0..b100`, `b0c..b100c`, `offline`), then pick one with `SendToProxy(5001, "ICON_CHANGED", { icon = state })`. Only send when the state changes.
- How a button driver finds the main driver:
  - It has a `Main Driver` DEVICE_SELECTOR property.
  - It sends `XXX_REGISTER_VIEW {DEVICE_ID}`; the main driver answers `XXX_VIEW_INFO {DEVICE_ID, WEB_URL}` and then pushes updates.
  - If there's no answer within 30 s, show "not responding". Re-register every 10 min so a restarted main driver relearns its buttons.
  - Store the last URL in persist so the button works straight after a reboot.
- The selector may hold the main driver's **proxy id**. Commands then arrive through `ReceivedFromProxy`, so pass anything matching `^XXX_` on to `ExecuteCommand`.

## 5. Saving settings (lesson from v0.1.60)

- `C4:PersistSetValue` alone **isn't safe**: settings came back as defaults after a reboot. The value may not reach disk before a restart.
- **Save every settings change in two places:** the persist value plus a `settings.json` file in driver storage (`C4:FileOpen` / `FileWrite` / `FileClose`). Each copy carries a `saved_at` timestamp; at start-up, use the newer copy that can be read.
- **Never save defaults over settings you couldn't read.** Flag it, run on defaults, log it, show it in a property, and only write again after the user saves.
- Add a read-only **"Settings Saved"** property showing the time of the last save, or the error.
- Merge settings over defaults: objects merge, arrays replace. Composer properties win over saved settings (keep the two in sync both ways).
- Offer a backup and restore that covers settings **plus** history files and learned values, and keeps the site's own connection details on restore.

## 6. Controller load

- Refreshing Navigators made the controller CPU spike. Fixes:
  - Serve pages gzipped with an ETag.
  - Pages poll only while visible, at a configurable rate, and back off up to 10× when the driver can't be reached.
  - Don't stack requests while one is waiting.
  - Use one handler for page requests.
- Send button updates only when the value actually changes (e.g. a new whole-number SoC).
- Poll only the register groups that are needed. Make groups switchable as Yes / No / Auto, where Auto turns on when the hardware is detected.
- Lessons from the Director logs of a working site (Energy Dashboard 0.1.165, FoxESS 0.1.94):
  - Every property update and SendDataToUI goes to every Navigator listening (13 on that site). Write status properties such as "Last Update" at most once a minute.
  - Give the page's state a key. When the page already has the current copy, reply `{same:true}`. Encode a changed state once and share it between open pages.
  - Send a web view's reply to its button once (base64 only), not also as plain text.
  - Answer a button's registration to that button only. Send an icon change on its own, not the button's whole info again.
  - In button drivers, write a persist value only when it changes.
  - Don't re-read another driver's variables when listeners already follow them; a full re-read every 5 minutes is enough.
  - Read tracked devices (whole variable lists) every 30 s, not every sample.
  - On a property change, restart only what that setting feeds.
  - Hold everyday state changes (importing / exporting) for 60 s before firing events, or a value near 0 fires them over and over.
  - `C4:SendToDevice` can run the other driver's reply before it returns. Set up anything the reply needs (the request record) before sending.

## 7. Test setup (keep it)

- **Lua tests run in Node through fengari** (`tests/run.js`). The runner **only runs files named `test_*.lua`**. Write output to a file rather than a pipe, because piped output is lost on a timeout.
- `tests/c4mock.lua` is a mock of the Control4 runtime: `mock.persist`, `mock.files`, `mock.timers`, `mock.advance(s)`, `mock.pump()`, `mock.http`, and the properties, variables and events. Test the real driver.lua end to end against it.
- **Don't** `mock.advance(24*3600)` in a test; it's very slow. Call the scheduled function with a future time instead.
- When a test boots the driver more than once, clear `mock.files["settings.json"]` and similar files, or the previous boot's newer file wins.
- `tests/sim_server.js` simulates the device (and a REST stand-in that can inject failures with `FAIL_RATE`) for checking the pages in a browser. Take Playwright screenshots at 960×528 for the kiosk layout and at phone width for portrait.
- Never rewrite a file in place with `open(p,'w').write(open(p).read())`: it empties the file.

## 8. Page and UI patterns I liked

- React pages bundled with esbuild into one HTML file per page in `www/`.
- **Settings page:**
  - A sidebar of sections.
  - Fields aligned in a grid.
  - Monitoring groups shown as cards with live values.
  - Tariff bands on draggable bars, with lanes when bands overlap.
  - Confirmation before anything disruptive, such as disconnecting.
- **Dashboard:**
  - An animated power-flow graphic. Dot speed and glow follow power as a share of each ring's maximum, and motion stops when the device asks for reduced motion.
  - Header pills for connection, mode (tinted, with time left on timed modes) and tariff.
  - Kiosk landscape puts the tab bar in a left sidebar. Portrait uses a two-row header with no clock.
  - The Alerts tab turns red while an alert is active, instead of showing banners.
- The loading screen is neutral grey until the first reply, so the page never flashes the wrong theme. The page shell starts dark.
- A light/dark toggle on every page. The order of precedence: what the viewer chose, then the button's Theme property, then dark.
- Include a "Copy diagnostics" JSON on error screens (href, protocol, user agent, recent failures). It made remote debugging possible.
- Keep a global pause switch for automation (we had it for load scenarios), reachable from the dashboard, programming and Composer.

## 9. Programming surface checklist

For each feature, add what's relevant:
- **Variables** (read-only, for programming).
- **Events**: appended, never reordered.
- **Conditionals** (BOOL/LIST/NUMBER).
- **Commands**, with their action buttons in Composer's Actions.
- **Composer properties** that mirror the Settings page.

Add a write-permission property (and an optional PIN) before any control from a dashboard.

## 10. Things I want considered from the start next time

- Plan where every setting and every learned value is stored, and test a reboot, a lost copy and an unreadable copy for each.
- Pick unusual default ports straight away (see section 3).
- Use the packaging rules in section 2 from the first build.
- Design pages for the Navigator bridge (section 3, item 2) from day one: `controller://` pages plus `C4.sendCommand` / `SendDataToUI` work on touchscreens and in the app, also away from home. Keep a plain-HTTP port only as a fallback.
- Keep the spec, the README "Not done yet" list and the driver's Documentation tab in step with what's built.
