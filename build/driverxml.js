// Generates driver.xml from one description, so Composer properties, actions, commands, events and conditionals
// always match what driver.lua handles. Packaging rules from CLAUDE.md section 2: no <?xml?> line, pure ASCII,
// headers in Control4's order, <version> as an integer.

// XML-escape; non-ASCII as character references so driver.xml is plain ASCII
const esc = s => String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
  .replace(/[^\x00-\x7f]/gu, c => `&#${c.codePointAt(0)};`);
const tag = (name, value) => `<${name}>${esc(value)}</${name}>`;

const P = {
  label: name => ({ name, type: "LABEL", def: name }),
  ro: (name, def = "") => ({ name, type: "STRING", def, ro: true }),
  list: (name, items, def) => ({ name, type: "LIST", items, def: def ?? items[0] }),
  int: (name, min, max, def) => ({ name, type: "RANGED_INTEGER", min, max, def }),
  str: (name, def = "") => ({ name, type: "STRING", def }),
  // a colour picker; the value is "r,g,b" (as Control4's Security Light driver)
  color: (name, def) => ({ name, type: "COLOR_SELECTOR", def }),
  // multi: several devices (the value is a comma-separated list of device ids)
  devices: (name, c4i, multi) => ({ name, type: "DEVICE_SELECTOR", items: [].concat(c4i), def: "", multi }),
};

function propertyXml(p) {
  let x = `<property>${tag("name", p.name)}${tag("type", p.type)}`;
  if (p.type === "LIST" || p.type === "DEVICE_SELECTOR") x += `<items>${p.items.map(i => tag("item", i)).join("")}</items>`;
  if (p.type === "DEVICE_SELECTOR") x += tag("multiselect", p.multi ? "true" : "false");
  if (p.min !== undefined) x += tag("minimum", p.min) + tag("maximum", p.max);
  x += tag("default", p.def) + tag("readonly", p.ro || p.type === "LABEL" ? "true" : "false");
  return x + "</property>";
}
const actionXml = a => `<action>${tag("name", a.label)}${tag("command", a.name)}</action>`;
function paramXml(p) {
  let x = `<param>${tag("name", p.name)}${tag("type", p.type)}`;
  if (p.items) x += `<items>${p.items.map(i => tag("item", i)).join("")}</items>`;
  return x + "</param>";
}
const commandXml = c => `<command>${tag("name", c.name)}${tag("description", c.desc)}<params>${(c.params || []).map(paramXml).join("")}</params></command>`;
function conditionalXml(c, i) {
  let x = `<conditional>${tag("id", i + 1)}${tag("name", c.name)}${tag("type", c.type)}${tag("condition_statement", c.text)}${tag("description", "NAME " + c.text)}`;
  if (c.items) x += `<items>${c.items.map(it => tag("item", it)).join("")}</items>`;
  if (c.min !== undefined) x += tag("minimum", c.min) + tag("maximum", c.max);
  return x + "</conditional>";
}
// events keep their ids: new ones are only ever added at the end of the list
const eventXml = (e, i) => `<event>${tag("id", i + 1)}${tag("name", e)}${tag("description", "NAME: " + e)}</event>`;

function deviceXml(d) {
  return `<devicedata>
  ${tag("copyright", d.copyright)}
  ${tag("manufacturer", d.manufacturer)}
  ${tag("name", d.name)}
  ${tag("model", d.model)}
  ${tag("creator", d.creator)}
  ${tag("created", d.date)}
  ${tag("modified", d.date)}
  ${tag("version", d.version)}
  <control>lua_gen</control>
  <controlmethod>IP</controlmethod>
  <driver>DriverWorks</driver>
  <minimum_os_version>3.0.0</minimum_os_version>
  <small image_source="c4z">icons/device_sm.png</small>
  <large image_source="c4z">icons/device_lg.png</large>
  <proxies>
    <proxy proxybindingid="5001" name="${esc(d.name)}" primary="True" image_source="c4z" large_image="icons/device_lg.png" small_image="icons/device_sm.png">uibutton</proxy>
  </proxies>
  <capabilities>${d.capabilities}</capabilities>
  <connections>${d.connections}</connections>
  <config>
    <script file="driver.lua"/>
    <documentation file="www/documentation.html"/>
${d.tabs.length ? `    <tabs>
${d.tabs.map(t => `      <tab file="${esc(t.file)}" name="${esc(t.name)}"/>`).join("\n")}
    </tabs>` : ""}
    <properties>
      ${d.properties.map(propertyXml).join("\n      ")}
    </properties>
    <actions>
      ${d.actions.map(actionXml).join("\n      ")}
    </actions>
    <commands>
      ${(d.commands || []).map(commandXml).join("\n      ")}
    </commands>
  </config>
  <events>
    ${d.events.map(eventXml).join("\n    ")}
  </events>
  <conditionals>
    ${(d.conditionals || []).map(conditionalXml).join("\n    ")}
  </conditionals>
</devicedata>
`;
}

// The driver's folder on the controller is its .c4z name.
const FOLDER = "intelligent_occupancy";
// The same list, in the same order, as EVENTS in driver.lua. Only ever add to the end: programming refers to events
// by id. Each room's own Occupied / Vacant events are added by the driver (ids from 1000).
const EVENTS = ["Mode Changed", "Automation Paused", "Automation Resumed", "Home Occupied", "Home Vacant", "Learning Ready",
  "Override Detected", "New Device Found", "Device Ready",
  "Control Enabled", "Control Disabled", "Room Control Enabled", "Room Control Disabled"];   // 0.3.18
const MODES = ["Setup", "Record", "Shadow", "Auto"];   // Auto from 0.4.0

// keypad Button Link connections for the whole home (each room's are added by the driver, from 1000)
const buttonLink = (id, name) => `
    <connection>
      <id>${id}</id><facing>6</facing><connectionname>${esc(name)}</connectionname><type>1</type>
      <consumer>False</consumer><audiosource>False</audiosource><videosource>False</videosource><linelevel>False</linelevel>
      <classes><class><classname>BUTTON_LINK</classname><autobind>False</autobind></class></classes><hidden>False</hidden>
    </connection>`;

// Composer refuses a driver with two properties of the same name (labels count too): check it here
function uniqueNames(d) {
  const seen = new Set();
  for (const p of d.properties) { if (seen.has(p.name)) throw new Error(`driver.xml: two properties named "${p.name}"`); seen.add(p.name); }
  return d;
}

function mainDriver(meta) {
  return deviceXml(uniqueNames({
    ...meta, name: "Intelligent Occupancy", model: "Intelligent Occupancy", manufacturer: "MechNizm Creative Studios",
    // the driver's own Navigator button opens the plan read-only (the live view): touchscreens and the app use
    // the Navigator bridge, so this works at home and away
    capabilities: `
    <web_view_url proxybindingid="5001">controller://driver/${FOLDER}/setup.html?view=1</web_view_url>
    <mobile_web_view_enabled>true</mobile_web_view_enabled>
    <navigator_display_option proxybindingid="5001">
      <display_icons>
${[1024, 512, 300, 90, 70].map(n => `        <Icon height="${n}" width="${n}">controller://driver/${FOLDER}/icons/device/experience_${n}.png</Icon>`).join("\n")}
      </display_icons>
    </navigator_display_option>
  `,
    connections: `
    <connection>
      <id>5001</id><facing>6</facing><connectionname>UIBUTTON</connectionname><type>2</type>
      <consumer>False</consumer><audiosource>False</audiosource><videosource>False</videosource><linelevel>False</linelevel>
      <classes><class><classname>UIBUTTON</classname></class></classes>
    </connection>${buttonLink(500, "Whole home: Enable automatic control")}${buttonLink(501, "Whole home: Disable automatic control")}${buttonLink(502, "Whole home: Toggle automatic control")}`,
    // Feedback (0.5.0): Auto mode's recent actions to score. Floorplan: the locked plan, as the Floorplan button shows it
    tabs: [{ file: "setup.html", name: "Setup" }, { file: "insights.html", name: "Insights" }, { file: "feedback.html", name: "Feedback" },
      { file: "floorplan.html", name: "Floorplan" }],
    properties: [
      P.label("Lights and Sensors"),
      P.devices("Lights", ["light_v2.c4i", "light.c4i"], true),
      P.devices("Motion Sensors", ["contactsingle_motionsensor_c4.c4i", "contactsingle_motionsensor.c4i"], true),
      P.devices("Contact Sensors", ["contactsingle_contactswitch_c4.c4i", "contactsingle_contactswitch.c4i"], true),
      P.ro("Devices", "Looking for lights and motion sensors"),
      P.label("Setup"),
      P.ro("Status", "Starting"), P.ro("Setup Checks", ""), P.ro("Floorplan Saved", ""), P.ro("Settings Saved", ""),
      P.label("Learning"),
      P.list("Mode", MODES),
      P.int("Learning Fade (days)", 7, 120, 30),
      P.ro("Learning Progress", "Not started"), P.ro("Recording Since", "Not started"), P.ro("Events Logged Today", "0"), P.ro("Model Saved", ""),
      P.label("Predictions and Auto Mode"),
      P.int("Prediction Confidence (%)", 10, 95, 60),
      P.int("Path Level (Day)", 0, 100, 0), P.int("Path Level (Evening)", 0, 100, 40), P.int("Path Level (Night)", 0, 100, 10),
      P.int("Path Timeout (s)", 15, 900, 45),
      P.list("Path Lights on Switches", ["No", "Yes"]),
      P.int("Ramp Time (s)", 0, 10, 2),
      P.list("Turn Off Empty Rooms", ["Yes", "No"]),
      P.int("Warning Time (s)", 0, 120, 20),
      P.int("Hold Time (min)", 1, 240, 30),
      P.int("Manual Off Delay (s)", 0, 120, 10),
      P.ro("Automation", "Running"),
      P.str("Latitude", ""), P.str("Longitude", ""),
      P.ro("Prediction Score", "Shadow mode not run yet"),
      P.label("Automatic Control"),
      P.ro("Control Status", "On in every room"),
      P.color("Enabled LED Color", "0,200,0"), P.color("Disabled LED Color", "200,0,0"),
      P.color("Whole Home Off LED Color", "200,120,0"), P.color("Button Off LED Color", "0,0,0"),
      P.list("Touchscreen Control", ["Allowed", "Not allowed"]),
      P.str("Touchscreen PIN", ""),
      P.label("Feedback on Auto Mode"),
      P.ro("Feedback", "Nothing yet"),
      P.list("Touchscreen Feedback", ["Allowed", "Not allowed"]),
      P.label("Driver"),
      P.list("Debug Level", ["Error", "Info", "Debug"]),
      P.ro("Driver Version", meta.versionLabel),
    ],
    actions: [{ label: "Look for devices again", name: "REFRESH_DEVICES" }, { label: "Write the setup checks to the Lua log", name: "CHECK_SETUP" },
      { label: "Write the learning report to the Lua log", name: "LEARNING_REPORT" },
      { label: "Relearn from history", name: "RELEARN_FROM_HISTORY" },
      { label: "Pause automation", name: "PAUSE_AUTOMATION" }, { label: "Resume automation", name: "RESUME_AUTOMATION" },
      { label: "Enable automatic control (whole home)", name: "ENABLE_CONTROL" }, { label: "Disable automatic control (whole home)", name: "DISABLE_CONTROL" }],
    commands: [
      { name: "SET_MODE", desc: "Set the mode to PARAM{Mode}", params: [{ name: "Mode", type: "LIST", items: MODES }] },
      { name: "FORGET_ROOM_LEARNING", desc: "Forget what was learned for room PARAM{Room}", params: [{ name: "Room", type: "STRING" }] },
      { name: "FORGET_ALL_LEARNING", desc: "Forget everything learned (type FORGET in PARAM{Confirm})", params: [{ name: "Confirm", type: "STRING" }] },
      { name: "RELEARN_FROM_HISTORY", desc: "Rebuild what was learned from the event log", params: [] },
      { name: "ENABLE_CONTROL", desc: "Enable automatic control in the whole home", params: [] },
      { name: "DISABLE_CONTROL", desc: "Disable automatic control in the whole home", params: [] },
      { name: "TOGGLE_CONTROL", desc: "Toggle automatic control in the whole home", params: [] },
      { name: "ENABLE_ROOM_CONTROL", desc: "Enable automatic control in PARAM{Room}", params: [{ name: "Room", type: "DYNAMIC_LIST" }] },
      { name: "DISABLE_ROOM_CONTROL", desc: "Disable automatic control in PARAM{Room}", params: [{ name: "Room", type: "DYNAMIC_LIST" }] },
      { name: "TOGGLE_ROOM_CONTROL", desc: "Toggle automatic control in PARAM{Room}", params: [{ name: "Room", type: "DYNAMIC_LIST" }] },
      // 0.4.1: the whole-home pause (Minutes empty or 0: until resumed)
      { name: "PAUSE_AUTOMATION", desc: "Pause automation for PARAM{Minutes} minutes (empty or 0: until resumed)", params: [{ name: "Minutes", type: "STRING" }] },
      { name: "RESUME_AUTOMATION", desc: "Resume automation", params: [] },
      { name: "TOGGLE_PAUSE", desc: "Pause automation (for PARAM{Minutes} minutes) or resume it", params: [{ name: "Minutes", type: "STRING" }] },
    ],
    conditionals: [
      { name: "MODE_IS", type: "LIST", text: "Mode is", items: MODES },
      { name: "HOME_OCCUPIED", type: "BOOL", text: "Someone is home (motion recently)" },
      { name: "LEARNING_PROGRESS", type: "NUMBER", text: "Learning progress (%)", min: 0, max: 100 },
      { name: "PREDICTION_SCORE", type: "NUMBER", text: "Prediction score, last 7 days (%)", min: 0, max: 100 },   // added in 0.3.0
      { name: "CONTROL_ENABLED", type: "BOOL", text: "Automatic control is on (whole home)" },   // added in 0.3.18: keep new ones at the end
      { name: "AUTOMATION_PAUSED", type: "BOOL", text: "Automation is paused" },   // 0.4.1
    ],
    events: EVENTS,
  }));
}

// The companion Navigator button: opens the main driver's Control page; its icon shows the state
const CONTROL_FOLDER = "intelligent_occupancy_control";
const CONTROL_STATES = ["enabled", "disabled", "partial", "offline"];
function controlDriver(meta) {
  const icons = st => [70, 90, 300, 512, 1024].map(n => `          <Icon height="${n}" width="${n}">controller://driver/${CONTROL_FOLDER}/icons/device/${st}_${n}.png</Icon>`).join("\n");
  return deviceXml(uniqueNames({
    ...meta, name: "Intelligent Occupancy Control", model: "Intelligent Occupancy Control", manufacturer: "MechNizm Creative Studios",
    // a plain toggle button: no web view, so a press reaches the driver (ReceivedFromProxy) and toggles its room
    capabilities: `
    <navigator_display_option proxybindingid="5001">
      <display_icons>
${icons("enabled")}
${[...CONTROL_STATES, ...CONTROL_STATES.map(st => "ring_" + st)].map(st => `        <state id="${st}">\n${icons(st)}\n        </state>`).join("\n")}
      </display_icons>
    </navigator_display_option>
  `,
    connections: `
    <connection>
      <id>5001</id><facing>6</facing><connectionname>UIBUTTON</connectionname><type>2</type>
      <consumer>False</consumer><audiosource>False</audiosource><videosource>False</videosource><linelevel>False</linelevel>
      <classes><class><classname>UIBUTTON</classname></class></classes>
    </connection>${buttonLink(300, "Enable automatic control")}${buttonLink(301, "Disable automatic control")}${buttonLink(302, "Toggle automatic control")}`,
    tabs: [],
    properties: [
      P.devices("Main Driver", ["intelligent_occupancy.c4z"], false),
      P.list("Show", ["Whole home"]),
      P.str("Room Name", ""),
      P.list("Icon Style", ["Glass switch", "Ring"]),   // 0.4.7
      P.ro("Status", "Looking for the Intelligent Occupancy driver"),
      P.list("Debug Level", ["Off", "Debug"]),
      P.ro("Driver Version", meta.versionLabel),
    ],
    actions: [{ label: "Toggle (as a press of the button)", name: "TOGGLE" }, { label: "Register with the main driver again", name: "REGISTER" }],
    commands: [], conditionals: [], events: [],
  }));
}

// The companion Floorplan button: the locked floorplan on touchscreens and in the app
const PLAN_FOLDER = "intelligent_occupancy_floorplan";
function planDriver(meta) {
  const icons = st => [70, 90, 300, 512, 1024].map(n => `          <Icon height="${n}" width="${n}">controller://driver/${PLAN_FOLDER}/icons/device/${st}_${n}.png</Icon>`).join("\n");
  return deviceXml(uniqueNames({
    ...meta, name: "Intelligent Occupancy Floorplan", model: "Intelligent Occupancy Floorplan", manufacturer: "MechNizm Creative Studios",
    capabilities: `
    <web_view_url proxybindingid="5001">controller://driver/${FOLDER}/setup.html?view=plan</web_view_url>
    <mobile_web_view_enabled>true</mobile_web_view_enabled>
    <navigator_display_option proxybindingid="5001">
      <display_icons>
${icons("plan")}
${["plan", "offline"].map(st => `        <state id="${st}">\n${icons(st)}\n        </state>`).join("\n")}
      </display_icons>
    </navigator_display_option>
  `,
    connections: `
    <connection>
      <id>5001</id><facing>6</facing><connectionname>UIBUTTON</connectionname><type>2</type>
      <consumer>False</consumer><audiosource>False</audiosource><videosource>False</videosource><linelevel>False</linelevel>
      <classes><class><classname>UIBUTTON</classname></class></classes>
    </connection>`,
    tabs: [],
    properties: [
      P.devices("Main Driver", ["intelligent_occupancy.c4z"], false),
      P.list("Start Floor", ["First floor"]),
      P.list("Light Switching", ["Allowed", "Not allowed"]),
      P.list("Room Off", ["Allowed", "Not allowed"]),
      P.list("Room Control", ["Allowed", "Not allowed"]),
      P.list("Switching At Start", ["Locked", "Unlocked"]),
      P.list("Theme", ["Driver default", "Dark", "Light"]),
      P.ro("Status", "Looking for the Intelligent Occupancy driver"),
      P.ro("Page Requests", "None yet"),
      P.list("Debug Level", ["Off", "Debug"]),
      P.ro("Driver Version", meta.versionLabel),
    ],
    actions: [{ label: "Register with the main driver again", name: "REGISTER" }],
    commands: [], conditionals: [], events: [],
  }));
}

// The companion Feedback button: Auto mode's recent actions to score, on touchscreens and in the app (0.5.0)
const FEEDBACK_FOLDER = "intelligent_occupancy_feedback";
const FEEDBACK_STATES = ["feedback", "feedback_new", "offline"];
function feedbackDriver(meta) {
  const icons = st => [70, 90, 300, 512, 1024].map(n => `          <Icon height="${n}" width="${n}">controller://driver/${FEEDBACK_FOLDER}/icons/device/${st}_${n}.png</Icon>`).join("\n");
  return deviceXml(uniqueNames({
    ...meta, name: "Intelligent Occupancy Feedback", model: "Intelligent Occupancy Feedback", manufacturer: "MechNizm Creative Studios",
    capabilities: `
    <web_view_url proxybindingid="5001">controller://driver/${FOLDER}/feedback.html?view=feedback</web_view_url>
    <mobile_web_view_enabled>true</mobile_web_view_enabled>
    <navigator_display_option proxybindingid="5001">
      <display_icons>
${icons("feedback")}
${FEEDBACK_STATES.map(st => `        <state id="${st}">\n${icons(st)}\n        </state>`).join("\n")}
      </display_icons>
    </navigator_display_option>
  `,
    connections: `
    <connection>
      <id>5001</id><facing>6</facing><connectionname>UIBUTTON</connectionname><type>2</type>
      <consumer>False</consumer><audiosource>False</audiosource><videosource>False</videosource><linelevel>False</linelevel>
      <classes><class><classname>UIBUTTON</classname></class></classes>
    </connection>`,
    tabs: [],
    properties: [
      P.devices("Main Driver", ["intelligent_occupancy.c4z"], false),
      P.list("Theme", ["Driver default", "Dark", "Light"]),
      P.ro("Status", "Looking for the Intelligent Occupancy driver"),
      P.ro("Page Requests", "None yet"),
      P.list("Debug Level", ["Off", "Debug"]),
      P.ro("Driver Version", meta.versionLabel),
    ],
    actions: [{ label: "Register with the main driver again", name: "REGISTER" }],
    commands: [], conditionals: [], events: [],
  }));
}

module.exports = { mainDriver, FOLDER, controlDriver, CONTROL_FOLDER, planDriver, PLAN_FOLDER, feedbackDriver, FEEDBACK_FOLDER, FEEDBACK_STATES };
