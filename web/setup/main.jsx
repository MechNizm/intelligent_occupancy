// Intelligent Occupancy: Setup page (Composer tab). Draw the home, place the lights and motion sensors, check
// that everything reports, then save. Spec: "Floorplan setup page".
import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { api, applyTheme, applyDriverTheme, download, pageOutOfDate, params } from "../shared/api.js";
import { bridgeMode } from "../shared/bridge.js";
import "../shared/ui.css";
import "../shared/glass.css";
import { Diagnostics } from "../shared/Diagnostics.jsx";
import { ThemeToggle } from "../shared/ThemeToggle.jsx";
import { Plan, ROOM_COLORS, devKey, settleAll, settleDevice, openingWidth, removeCorner, ShowSplit, CTL_MODES, ctlMode } from "./plan.jsx";
import { coveredRooms, newId, round, snapTo, splitPolygon, openPlanPairs } from "./geom.js";
import { findRooms } from "./autorooms.js";
import "./setup.css";

applyTheme();
// Opened from the Navigator button (touchscreens, the app): the plan with live lights and sensors, nothing to edit
// the Intelligent Occupancy Floorplan button: locked plan, lights and room AV by touch. The main driver's Floorplan
// tab in Composer opens it too (floorplan.html passes Composer's ?apihost=... on to setup.html?view=plan)
const PLAN = params.get("view") === "plan";
const VIEW = params.get("view") === "1" || PLAN || bridgeMode === "navigator";
const clone = o => JSON.parse(JSON.stringify(o));
const arr = x => (Array.isArray(x) ? x : []);
const hm = t => { if (!t) return ""; const d = new Date(t * 1000); return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`; };
const when = t => { if (!t) return "never"; const d = new Date(t * 1000); const today = new Date().toDateString() === d.toDateString(); return today ? hm(t) : `${d.toLocaleDateString()} ${hm(t)}`; };
const ago = (t, now) => { if (!t) return ""; const s = Math.max(0, Math.round(now - t)); return s < 60 ? `${s} s ago` : s < 3600 ? `${Math.round(s / 60)} min ago` : `${Math.round(s / 3600)} h ago`; };

const ROOM_TYPES = [["bedroom", "Bedroom"], ["bathroom", "Bathroom"], ["hall", "Hall or landing"], ["kitchen", "Kitchen"], ["living", "Living area"], ["outside", "Outside"], ["other", "Other"]];
const OPENING_TYPES = [["door", "Door"], ["sliding", "Sliding door"], ["garage", "Garage door"], ["arch", "Open archway"], ["stairs", "Stairs"]];
const LIGHT_TYPES = [["dimmer", "Dimmer"], ["switch", "Switch (on or off only)"], ["colour", "Colour or tunable white"]];
const SECTIONS = [["plan", "Floorplan"], ["rooms", "Rooms"], ["devices", "Devices"], ["scenes", "Scenes"], ["control", "Control"], ["checks", "Checks"], ["settings", "Settings"], ["backup", "Backup"]];

// Lua sends empty lists as {}: put the list fields back
function normalise(fp) {
  const p = clone(fp);
  p.floors = arr(p.floors).map(f => ({ ...f, image: { on: false, opacity: 0.5, x: 0, y: 0, w: f.w, h: f.h, ...(f.image || {}) } }));
  p.rooms = arr(p.rooms).map(r => ({ ...r, points: arr(r.points) }));
  p.openings = arr(p.openings).map(o => ({ ...o, rooms: arr(o.rooms) }));
  p.devices = arr(p.devices).map(d => ({ ...d, room: d.room || null, shared: arr(d.shared), covers: arr(d.covers) }));
  p.scenes = arr(p.scenes).map(x => ({ ...x, room: x.room || null, shared: arr(x.shared) }));
  return p;
}

function App() {
  const [data, setData] = useState(null);
  const [err, setErr] = useState(null);
  const [fp, setFp] = useState(null);
  const fpRef = useRef(null);
  const past = useRef([]), future = useRef([]), dragBase = useRef(null);
  const [, bump] = useState(0);
  const [baseRev, setBaseRev] = useState(0);
  const [savedJson, setSavedJson] = useState("");
  const [section, setSection] = useState("plan");
  const [floorId, setFloorId] = useState("f1");
  const [sel, setSel] = useState(null);
  const [tool, setTool] = useState("select");
  const [live, setLive] = useState({});
  const [checks, setChecks] = useState(null);
  const [images, setImages] = useState({});
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState(null);
  const [sheet, setSheet] = useState(null);
  const [side, setSide] = useState("devices");
  const liveKey = useRef(null);
  const clockOffset = useRef(0);   // the controller's clock minus this computer's, for "2 min ago"

  const say = useCallback((text, bad) => { setNotice({ text, bad }); clearTimeout(say.t); say.t = setTimeout(() => setNotice(null), bad ? 7000 : 3500); }, []);
  const setPlan = p => { fpRef.current = p; setFp(p); };

  // ---- load ----
  const loaded = useCallback((s, keepEdits) => {
    applyDriverTheme(s.settings && s.settings.ui);
    if (pageOutOfDate(s.version)) return;
    const p = normalise(s.floorplan);
    if (s.now) clockOffset.current = s.now - Date.now() / 1000;
    setData(s);
    setChecks(s.checks);
    setLive(s.live || {}); liveKey.current = s.live_key;
    if (!keepEdits) {
      setPlan(p); past.current = []; future.current = []; setSavedJson(JSON.stringify(p)); setBaseRev(p.rev);
      // sensors whose rooms were worked out before coverage stopped at walls (0.3.20): work them out again; the
      // change shows as unsaved, so it's seen before it's used
      if (!VIEW) {
        const again = settleAll(clone(p));
        const changed = again.devices.filter((d, i) => d.kind === "sensor" && JSON.stringify(d.covers) !== JSON.stringify(p.devices[i].covers));
        if (changed.length) {
          setPlan(again);
          setTimeout(() => say(`${changed.length} motion sensor${changed.length === 1 ? "'s" : "s'"} rooms worked out again: what a sensor sees now stops at walls. Check them, then Save.`), 300);
        }
      }
    }
    setFloorId(f => (p.floors.some(x => x.id === f) ? f : (PLAN && p.floors.some(x => x.id === params.get("floor")) ? params.get("floor") : p.floors[0].id)));
    for (const f of p.floors) if (f.image && (f.image.on || PLAN) && !images[f.id]) api(`/api/floorplan/image?floor=${encodeURIComponent(f.id)}`).then(r => r.data && setImages(m => ({ ...m, [f.id]: r.data }))).catch(() => {});
  }, [images]);
  useEffect(() => { api("/api/state").then(s => loaded(s)).catch(e => setErr(e)); }, []);

  // ---- live state: every 2 s while the page is visible; slower while the driver can't be reached ----
  useEffect(() => {
    let stop = false, timer, fails = 0, waiting = false;
    const tick = async () => {
      if (stop) return;
      if (!document.hidden && !waiting && data) {
        waiting = true;
        try {
          const r = await api(`/api/live?key=${liveKey.current ?? ""}`);
          fails = 0;
          if (!r.same) { setLive(r.live || {}); liveKey.current = r.key; if (r.checks) setChecks(r.checks); }
        } catch (e) { fails = Math.min(fails + 1, 4); }
        waiting = false;
      }
      timer = setTimeout(tick, 2000 * [1, 2, 3, 6, 10][fails]);
    };
    timer = setTimeout(tick, 2000);
    return () => { stop = true; clearTimeout(timer); };
  }, [!!data]);

  // ---- editing with undo ----
  const edit = useCallback(fn => {
    const cur = fpRef.current, next = clone(cur);
    fn(next);
    past.current.push(cur); if (past.current.length > 100) past.current.shift();
    future.current = [];
    setPlan(next);
  }, []);
  const begin = useCallback(() => { dragBase.current = fpRef.current; }, []);
  const preview = useCallback(fn => { const next = clone(fpRef.current); fn(next); setPlan(next); }, []);
  const end = useCallback(() => {
    const base = dragBase.current; dragBase.current = null;
    if (base && base !== fpRef.current && JSON.stringify(base) !== JSON.stringify(fpRef.current)) { past.current.push(base); future.current = []; bump(x => x + 1); }
  }, []);
  const undo = () => { if (!past.current.length) return; future.current.push(fpRef.current); setPlan(past.current.pop()); };
  const redo = () => { if (!future.current.length) return; past.current.push(fpRef.current); setPlan(future.current.pop()); };
  const dirty = fp && JSON.stringify(fp) !== savedJson;

  useEffect(() => {
    const k = e => {
      if (e.target && /input|textarea|select/i.test(e.target.tagName)) return;
      const mod = e.ctrlKey || e.metaKey;
      if (mod && e.key.toLowerCase() === "z") { e.preventDefault(); e.shiftKey ? redo() : undo(); return; }
      if (mod && e.key.toLowerCase() === "y") { e.preventDefault(); redo(); return; }
      if (mod && e.key.toLowerCase() === "s") { e.preventDefault(); save(); return; }
      if (section !== "plan" || mod) return;
      if ((e.key === "Delete" || e.key === "Backspace") && sel) {
        e.preventDefault();
        // a selected corner goes on its own; otherwise the room, opening or device
        if (sel.kind === "room" && sel.corner != null) { if (removeCorner(edit, fpRef.current, sel.id, sel.corner, t => say(t))) setSel({ kind: "room", id: sel.id }); }
        else remove(sel);
        return;
      }
      const t = { v: "select", r: "rect", p: "poly", d: "opening", h: "pan", m: "measure" }[e.key.toLowerCase()];
      if (t) setTool(t);
    };
    const leave = e => { if (dirty) { e.preventDefault(); e.returnValue = ""; } };
    window.addEventListener("keydown", k); window.addEventListener("beforeunload", leave);
    return () => { window.removeEventListener("keydown", k); window.removeEventListener("beforeunload", leave); };
  });

  function remove(s) {
    if (s.kind === "room") edit(p => { p.rooms = p.rooms.filter(r => r.id !== s.id); p.openings = p.openings.filter(o => !o.rooms.includes(s.id)); settleAll(p); });
    if (s.kind === "opening") edit(p => { p.openings = p.openings.filter(o => o.id !== s.id); });
    if (s.kind === "device") edit(p => { p.devices = p.devices.filter(d => devKey(d) !== s.id); });
    setSel(null);
  }

  // ---- saving ----
  async function save(force) {
    if (!fpRef.current || busy) return;
    const p = fpRef.current;
    const half = p.openings.filter(o => !o.rooms[1]);
    if (half.length && !force) { setSheet({ kind: "half", n: half.length }); return; }
    setBusy(true);
    try {
      const r = await api("/api/floorplan", { method: "PUT", body: { floorplan: p, base_rev: baseRev, force: force === "overwrite" } });
      const np = normalise(r.floorplan);
      setPlan(np); setSavedJson(JSON.stringify(np)); setBaseRev(r.rev); setChecks(r.checks);
      if (r.live) { setLive(r.live); liveKey.current = r.live_key; }
      setData(d => ({ ...d, saved: { floorplan: r.saved_at, has_prev: true }, issues: [] }));
      say(r.checks && r.checks.ready ? "Saved. Ready for Record." : "Saved.");
    } catch (e) {
      if (e.status === 409) setSheet({ kind: "conflict" });
      else say("Couldn't save: " + e.message, true);
    } finally { setBusy(false); }
  }
  async function revert() {
    setSheet(null); setBusy(true);
    try { const s = await api("/api/floorplan/revert", { method: "POST" }); loaded(s); say("Back to the earlier save."); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  async function reloadFromDriver() {
    setSheet(null);
    try { const s = await api("/api/state"); loaded(s); say("Loaded the floorplan as last saved."); } catch (e) { say(e.message, true); }
  }

  if (err) return <div className="std page-error"><h1>Intelligent Occupancy</h1><p className="err">{String(err.message || err)}</p>
    {/didn't answer/.test(String(err.message)) && <p className="muted">Composer passed the request on, but the driver never replied. It has usually stopped with an error at start-up: open the driver's Lua tab in Composer and look for a red error line, then send it with the report below.</p>}
    <Diagnostics error={err} /></div>;
  if (!data || !fp) return null;
  if (VIEW) return <LiveView fp={fp} data={data} live={live} setLive={setLive} floorId={floorId} setFloorId={setFloorId} images={images} />;

  const devices = {};
  for (const d of arr(data.devices)) devices[devKey(d)] = d;
  const floor = fp.floors.find(f => f.id === floorId) || fp.floors[0];
  const now = Date.now() / 1000 + clockOffset.current;
  const ctx = { fp, edit, devices, live, setLive, floor, sel, setSel, setSection, setFloorId, setTool, images, setImages, say, now, data, checks, setSheet, setSide, dirty };

  return <div className="std app">
    <aside className="nav">
      <div className="brand"><Mark /><div><b>Intelligent Occupancy</b><small>Setup</small></div></div>
      <nav>{SECTIONS.map(([id, label]) => <button key={id} type="button" aria-current={section === id ? "page" : undefined} onClick={() => setSection(id)}>
        {label}{id === "checks" && checks && <span className={"dot " + (checks.ready ? "ok" : "bad")} aria-label={checks.ready ? "ready" : "problems"} />}</button>)}</nav>
      <div className="nav-foot"><ThemeToggle /><small className="muted num">v{data.version}</small></div>
    </aside>
    <main>
      <header className="top">
        <div className="pills">
          <span className={"pill " + (dirty ? "warn" : "ok")}>{busy ? "Saving…" : dirty ? "Unsaved changes" : data.saved.floorplan ? `Saved ${when(data.saved.floorplan)}` : "Not saved yet"}</span>
          {checks && <button type="button" className={"pill " + (checks.ready ? "ok" : "bad")} onClick={() => setSection("checks")} title="As last saved">{checks.summary}</button>}
          {data.mode === "Record" && <span className="pill ok" title="Changes to the plan are used for learning as soon as they're saved">Recording</span>}
        </div>
        <div className="row">
          <button type="button" className="btn small" onClick={undo} disabled={!past.current.length} data-tip="Undo the last change  ·  Ctrl+Z">Undo</button>
          <button type="button" className="btn small" onClick={redo} disabled={!future.current.length} data-tip="Redo  ·  Ctrl+Shift+Z">Redo</button>
          <button type="button" className="btn primary" onClick={() => save()} disabled={busy || !dirty} data-tip="Save the floorplan to the driver  ·  Ctrl+S">Save</button>
        </div>
      </header>
      {arr(data.issues).map((t, i) => <div key={i} className="banner bad">{t}</div>)}
      {section === "plan" && <PlanSection {...ctx} tool={tool} begin={begin} preview={preview} end={end} side={side} setSide={setSide} remove={remove} snap={data.settings.setup.snap !== false} idlePulse={data.settings.setup.idle_pulse !== false} />}
      {section === "rooms" && <RoomsSection {...ctx} />}
      {section === "devices" && <DevicesSection {...ctx} loaded={loaded} />}
      {section === "scenes" && <ScenesSection {...ctx} />}
      {section === "control" && <ControlSection {...ctx} />}
      {section === "checks" && <ChecksSection {...ctx} dirty={dirty} />}
      {section === "settings" && <SettingsSection {...ctx} setData={setData} />}
      {section === "backup" && <BackupSection {...ctx} loaded={loaded} dirty={dirty} revert={() => setSheet({ kind: "revert" })} />}
    </main>
    {notice && <div className={"toast" + (notice.bad ? " bad" : "")} role="status">{notice.text}</div>}
    {sheet && <Sheet onClose={() => setSheet(null)}>
      {sheet.kind === "conflict" && <>
        <h3>Saved from another page</h3>
        <p className="muted">Someone saved the floorplan from another Setup tab since this one opened. Load their version (your changes here are lost), or save yours over it.</p>
        <div className="row"><button className="btn" type="button" onClick={reloadFromDriver}>Load theirs</button>
          <button className="btn danger" type="button" onClick={() => { setSheet(null); save("overwrite"); }}>Save mine over it</button></div>
      </>}
      {sheet.kind === "half" && <>
        <h3>Stairs with nowhere to go</h3>
        <p className="muted">{sheet.n === 1 ? "One set of stairs doesn't" : `${sheet.n} sets of stairs don't`} say which room they lead to, so {sheet.n === 1 ? "it" : "they"} won't be saved. Choose the room for each, or save without them.</p>
        <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Go back</button>
          <button className="btn danger" type="button" onClick={() => { setSheet(null); edit(p => { p.openings = p.openings.filter(o => o.rooms[1]); }); setTimeout(() => save(true), 0); }}>Save without them</button></div>
      </>}
      {sheet.kind === "revert" && <>
        <h3>Go back to the earlier save?</h3>
        <p className="muted">The floorplan goes back to how it was before the last save{dirty ? ", and the changes you haven't saved are lost" : ""}. You can only go back one save.</p>
        <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button><button className="btn danger" type="button" onClick={revert}>Go back</button></div>
      </>}
      {(sheet.kind === "restore" || sheet.kind === "copy") && sheet.node}
      {sheet.kind === "measure" && <MeasureSheet {...sheet} fp={fp} edit={edit} close={() => setSheet(null)} say={say} />}
      {sheet.kind === "delete-floor" && sheet.node}
    </Sheet>}
  </div>;
}

// Read-only plan for touchscreens and the app: what each light and sensor is doing now. The floorplan button
// (?view=plan) adds the show / hide buttons, the background picture, and (unlocked, where its properties allow)
// lights switched by a tap and a room's audio and video turned off by a tap on its TV and speaker.
const VIEW_KEY = "io-plan-view-" + (params.get("v") || "");   // this button's view, kept by the screen too
const SHOW_ITEMS = [["names", "Names"], ["doors", "Doors"], ["lights", "Lights"], ["sensors", "Sensors"], ["av", "AV"], ["control", "Control"]];
// which show / hide button a device is under: lights (and extract fans, drawn with them) or sensors
const showKindOf = key => (key.startsWith("light:") || key.startsWith("fan:") ? "lights" : "sensors");
function LiveView({ fp, data, live, setLive, floorId, setFloorId, images }) {
  const devices = {};
  for (const d of arr(data.devices)) devices[devKey(d)] = d;
  const floor = fp.floors.find(f => f.id === floorId) || fp.floors[0];
  const [view, setView] = useState(null);          // GET /api/view: what this button may switch, its saved view
  // the saved view, so the plan is drawn as it was left: the copy this screen kept last time (if it keeps page
  // storage), until the driver's copy arrives; the floorplan page isn't drawn until one of them is there
  const cached = useMemo(() => { if (!PLAN) return null; try { return JSON.parse(localStorage.getItem(VIEW_KEY) || "null"); } catch (e) { return null; } }, []);
  const [prefsReady, setPrefsReady] = useState(!PLAN || !!cached);
  const [show, setShow] = useState(() => ({ names: true, doors: true, lights: true, sensors: true, av: true, control: true, ...((cached && cached.show) || {}) }));
  const [pic, setPic] = useState(() => (cached && (cached.picture != null || cached.opacity != null) ? { all: { on: cached.picture, opacity: cached.opacity } } : {}));   // (null = as drawn)
  // the lock as it was left (saved with the view); the button's Switching At Start until it has been used
  const [unlocked, setUnlocked] = useState(() => !!(cached && cached.unlocked === true));
  const [panel, setPanel] = useState(false);
  const [scale, setScale] = useState(() => (cached && Number(cached.scale) > 0 ? Number(cached.scale) : 1));   // Icon size (saved for this button)
  const [confirm, setConfirm] = useState(null);    // the room to turn off
  const [notice, setNotice] = useState(null);
  const [busy, setBusy] = useState(false);
  const say = (text, bad) => { setNotice({ text, bad }); clearTimeout(say.t); say.t = setTimeout(() => setNotice(null), bad ? 5000 : 2200); };
  useEffect(() => {
    if (!PLAN) return;
    api("/api/view").then(v => {
      setView(v); setUnlocked(v.prefs && typeof v.prefs.unlocked === "boolean" ? v.prefs.unlocked : !!v.unlocked);
      const p = v.prefs || {};
      setShow({ names: true, doors: true, lights: true, sensors: true, av: true, control: true, ...(p.show || {}) });
      setPic(p.picture != null || p.opacity != null ? { all: { on: p.picture, opacity: p.opacity } } : {});
      setScale(Number(p.scale) > 0 ? Number(p.scale) : 1);
      try { localStorage.setItem(VIEW_KEY, JSON.stringify(p)); } catch (e) {}
      setPrefsReady(true);
    }).catch(() => { setView({ kind: "view" }); setPrefsReady(true); });
  }, []);
  // the viewer's choices are kept in the driver for this button (the touchscreen's browser may not keep them)
  const scaleRef = useRef(1);
  scaleRef.current = scale;
  const lockRef = useRef(null);
  lockRef.current = unlocked;
  const savePrefs = (sh, pc, sc, lk) => {
    if (!PLAN) return;
    const body = { show: sh, picture: pc.on, opacity: pc.opacity, scale: sc ?? scaleRef.current, unlocked: lk ?? lockRef.current };
    try { localStorage.setItem(VIEW_KEY, JSON.stringify(body)); } catch (e) {}
    api("/api/view/prefs", { method: "PUT", body }).catch(() => {});
  };
  // the slider saves when it stops moving, not at every step
  const setIconScale = v => { setScale(v); clearTimeout(setIconScale.t); setIconScale.t = setTimeout(() => savePrefs(show, pic.all || {}, v), 600); };
  const toggle = k => { const n = { ...show, [k]: !show[k] }; setShow(n); savePrefs(n, pic.all || {}); };
  const picNow = { on: floor.image && floor.image.on, opacity: floor.image ? floor.image.opacity : 0.5, ...Object.fromEntries(Object.entries(pic.all || {}).filter(([, v]) => v != null)) };
  const setPicture = ch => { const n = { ...(pic.all || {}), ...ch }; setPic({ all: n }); savePrefs(show, n); };
  const hasPicture = !!images[floor.id];
  const shown = { ...fp, floors: fp.floors.map(f => f.id !== floor.id || !f.image ? f : { ...f, image: { ...f.image, on: !!picNow.on && hasPicture, opacity: picNow.opacity } }) };

  const can = view && view.kind === "plan";
  async function tap(t) {
    if (!can) return;
    if (t.kind === "device" && t.id.startsWith("light:")) {
      if (!view.lights) { say("Switching lights is turned off for this button (its Light Switching property in Composer).", true); return; }
      if (!unlocked) { say("Unlock to switch lights: tap the lock at the top.", true); return; }
      const id = Number(t.id.slice(6)), d = devices[t.id] || {};
      const was = (live[id] || {}).level || 0;
      setBusy(true);
      try {
        await api("/api/light", { method: "POST", body: { id, on: was === 0 } });
        setLive && setLive(l => ({ ...l, [id]: { ...(l[id] || {}), level: was === 0 ? Math.max(1, l[id] && l[id].level || 100) : 0 } }));
        say(`${d.name || "Light"} ${was === 0 ? "on" : "off"}`);
      } catch (e) { say(e.message, true); } finally { setBusy(false); }
      return;
    }
    if (t.kind === "ctl") {
      const r = fp.rooms.find(x => x.id === t.room);
      if (!view.control) { say("Turning rooms' automatic control on and off isn't allowed from this button (its Room Control property in Composer).", true); return; }
      if (!unlocked) { say("Unlock to turn a room's automatic control on or off: tap the lock.", true); return; }
      setBusy(true);
      try {
        const c = await api("/api/room/control", { method: "POST", body: { room: t.room } });
        setLive && setLive(l => ({ ...l, [`ctl:${t.room}`]: { on: c.on, why: c.why || undefined } }));
        say(`${r ? r.name : "Room"}: automatic control ${c.on ? "on" : c.why === "home" ? "on, but the whole home is off" : "off"}`);
      } catch (e) { say(e.message, true); } finally { setBusy(false); }
      return;
    }
    if (t.kind === "av") {
      const a = live[`av:${t.room}`];
      const r = fp.rooms.find(x => x.id === t.room);
      if (!a || !a.on) { say(`${r ? r.name : "The room"}: audio and video are off.`); return; }
      if (!view.roomoff) { say("Turning rooms off is turned off for this button (its Room Off property in Composer).", true); return; }
      if (!unlocked) { say("Unlock to turn a room off: tap the lock at the top.", true); return; }
      setConfirm(r);
    }
  }
  async function roomOff() {
    const r = confirm; setConfirm(null); setBusy(true);
    try { await api("/api/room/off", { method: "POST", body: { room: r.id } }); say(`${r.name}: turning off`); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }

  const on = fp.devices.filter(d => d.kind === "light" && (live[d.id] || {}).level > 0).length;
  const motion = fp.devices.filter(d => d.kind === "sensor" && (live[d.id] || {}).motion).length;
  const av = fp.rooms.filter(r => (live[`av:${r.id}`] || {}).on).length;
  const ctlOff = fp.rooms.filter(r => live[`ctl:${r.id}`] && !live[`ctl:${r.id}`].on).length;
  const homeOff = live["ctl:home"] && !live["ctl:home"].on;
  const none = () => {};
  const switching = can && (view.lights || view.roomoff || view.control);
  // the map takes the screen; floors, status, the lock and the view settings are in a column on the right
  // (in portrait, a band along the top)
  return <div className={"std liveview railview" + (PLAN ? " planview" : "")}>
    <div className="map">
      {!prefsReady ? null : fp.rooms.length === 0 ? <p className="pad muted">No floorplan yet. Draw it on the Setup tab of the Intelligent Occupancy driver in Composer.</p>
        : <Plan fp={shown} floorId={floor.id} devices={devices} live={live} sel={null} setSel={none} tool="pan" setTool={none}
          edit={none} begin={none} preview={none} end={none} snap={false} image={images[floor.id]} onNotice={none} fitRooms show={show}
          iconScale={scale} onTap={can ? t => { if (!busy) tap(t); } : undefined} />}
    </div>
    <aside className="rail">
      {fp.floors.length > 1 && <div className="rail-floors" role="tablist">{fp.floors.map(f => <button key={f.id} role="tab" type="button" aria-selected={f.id === floor.id} onClick={() => setFloorId(f.id)}>{f.name}</button>)}</div>}
      {!panel && <div className="rail-pills">
        <span className="pill">{on} light{on === 1 ? "" : "s"} on</span>
        {!PLAN && <span className={"pill" + (motion ? " ok" : "")}>{motion ? `Motion in ${motion}` : "No motion"}</span>}
        {av > 0 && <span className="pill av-pill">AV on in {av} room{av === 1 ? "" : "s"}</span>}
        {homeOff ? <span className="pill bad">Control off</span> : ctlOff > 0 && <span className="pill warn">Control off in {ctlOff}</span>}
      </div>}
      {switching && <button type="button" className={"btn small lock" + (unlocked ? " open" : "")} aria-pressed={unlocked} onClick={() => { const u = !unlocked; setUnlocked(u); savePrefs(show, pic.all || {}, undefined, u); }}
        title={unlocked ? "Tapping a light switches it, a room's TV or speaker turns the room off, and a room's name turns its automatic control on or off. Tap to lock." : "Locked: taps don't switch anything. Tap to unlock."}>
        <LockIcon open={unlocked} />{unlocked ? "Control on" : "Locked"}</button>}
      {PLAN && view && view.kind !== "plan" && <p className="rail-note">View only: this page isn't linked to its Floorplan button yet. Check the button's Main Driver and Status in Composer.</p>}
      {PLAN && <button type="button" className="btn small" aria-pressed={panel} aria-expanded={panel} onClick={() => setPanel(x => !x)}>View</button>}
      {PLAN && panel && <div className="view-panel inrail" role="group" aria-label="What the plan shows">
        <div className="showhide">{SHOW_ITEMS.map(([k, label]) => k === "lights" || k === "sensors" || k === "control"
          ? <ShowSplit key={k} label={label} value={show[k]} onChange={v => { const n = { ...show, [k]: v }; setShow(n); savePrefs(n, pic.all || {}); }}
            {...(k === "control" ? { modes: CTL_MODES, norm: ctlMode, what: "How each room's automatic control is shown" } : {})} />
          : <button key={k} type="button" className="btn small" aria-pressed={show[k] !== false} onClick={() => toggle(k)}>{label === "Names" ? "Room names" : label}</button>)}</div>
        <label className="range">Icon size <span className="num">{Math.round(scale * 100)}%</span>
          <input type="range" min="0.6" max="2" step="0.1" value={scale} onChange={e => setIconScale(Number(e.target.value))} /></label>
        <button type="button" className="btn small" aria-pressed={!!picNow.on && hasPicture} disabled={!hasPicture} onClick={() => setPicture({ on: !picNow.on })}
          title={hasPicture ? "The floor's background picture" : "This floor has no background picture (add one on the Setup tab)"}>Picture</button>
        <label className={"range" + (hasPicture && picNow.on ? "" : " muted")}>Opacity <span className="num">{Math.round((picNow.opacity ?? 0.5) * 100)}%</span>
          <input type="range" min="0.1" max="1" step="0.05" value={picNow.opacity ?? 0.5} disabled={!hasPicture || !picNow.on}
            onChange={e => setPicture({ opacity: Number(e.target.value) })} /></label>
        {(pic.all && (pic.all.on != null || pic.all.opacity != null)) && <button type="button" className="btn small" onClick={() => { setPic({}); savePrefs(show, {}); }}>Picture as drawn</button>}
      </div>}
      <div className="grow" />
      <ThemeToggle />
    </aside>
    {confirm && <Sheet onClose={() => setConfirm(null)}>
      <h3>Turn off {confirm.name}?</h3>
      <p className="muted">Its TV, speakers and sources are turned off, the same as Room Off on a touchscreen. What was playing can't be turned back on from here.</p>
      <div className="row end"><button type="button" className="btn" onClick={() => setConfirm(null)}>Cancel</button>
        <button type="button" className="btn danger" onClick={roomOff}>Turn off</button></div>
    </Sheet>}
    {notice && <div className={"toast" + (notice.bad ? " bad" : "")} role="status">{notice.text}</div>}
  </div>;
}
function LockIcon({ open }) {
  return <svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><rect x="3" y="7" width="10" height="7" rx="1.5" fill="currentColor" />
    <path d={open ? "M5 7V5a3 3 0 015.6-1.5" : "M5 7V5a3 3 0 016 0v2"} fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" /></svg>;
}

function Mark() {
  return <svg viewBox="0 0 32 32" width="30" height="30" aria-hidden="true"><rect x="2" y="2" width="28" height="28" rx="7" fill="var(--accent)" fillOpacity=".16" stroke="var(--accent)" strokeWidth="1.5" />
    <path d="M9 23V13l7-5 7 5v10" fill="none" stroke="var(--accent)" strokeWidth="1.8" strokeLinejoin="round" /><circle cx="16" cy="17" r="2.6" fill="var(--lamp)" /></svg>;
}

function Sheet({ children, onClose }) {
  useEffect(() => { const k = e => e.key === "Escape" && onClose(); window.addEventListener("keydown", k); return () => window.removeEventListener("keydown", k); }, []);
  return <div className="sheet" onPointerDown={e => e.target === e.currentTarget && onClose()}><div className="box" role="dialog" aria-modal="true">{children}</div></div>;
}

// ---------------------------------------------------------------------------------------------------------
// Floorplan
// ---------------------------------------------------------------------------------------------------------
const TOOLS = [["select", "Select", "V"], ["rect", "Room", "R"], ["poly", "Room shape", "P"], ["opening", "Door or stairs", "D"], ["pan", "Move view", "H"], ["measure", "Set the scale", "M"]];
// what each tool does, for its tooltip
const TOOL_TIPS = {
  select: "Click a room, door, light or sensor to change it on the right. Drag to move it. On a selected room, drag a corner to reshape it, or double-click a corner to remove it.",
  rect: "Drag across the floor to draw a rectangular room.",
  poly: "Click each corner of an L-shaped or angled room. Click the first corner again, double-click or press Enter to finish.",
  opening: "Click the wall between two rooms to add a door. On an outside edge it becomes stairs to another floor.",
  pan: "Drag to move around the plan. The mouse wheel zooms in and out.",
  measure: "Click both ends of a wall you know the length of (or drag along it), then type its real length. The picture is resized to match.",
};
function ToolIcon({ id }) {
  const st = { fill: "none", stroke: "currentColor", strokeWidth: 1.7, strokeLinecap: "round", strokeLinejoin: "round" };
  const d = { select: "M6 4l12 7-5 1.5L10.5 18z", rect: "M4 6h16v12H4z", poly: "M4 5h9v6h7v8H4z", opening: "M4 12h4M16 12h4M8 12a4 4 0 018 0", pan: "M12 3v18M3 12h18M12 3l-2.5 2.5M12 3l2.5 2.5M12 21l-2.5-2.5M12 21l2.5-2.5M3 12l2.5-2.5M3 12l2.5 2.5M21 12l-2.5-2.5M21 12l-2.5 2.5",
    measure: "M3 16L16 3l5 5L8 21zM7 12l2 2M10 9l2 2M13 6l2 2" }[id];
  return <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d={d} {...st} /></svg>;
}

function PlanSection(props) {
  const { fp, edit, floor, setFloorId, tool, setTool, images, devices, live, sel, setSel, begin, preview, end, side, setSide, say, snap, setSheet, idlePulse } = props;
  function addFloor() {
    const id = newId("f");
    const n = fp.floors.length;
    edit(p => { p.floors.push({ id, name: ["Ground", "First", "Second", "Third", "Basement", "Outside", "Attic", "Floor 8"][n] || `Floor ${n + 1}`, w: floor.w, h: floor.h, image: { on: false, opacity: 0.5, x: 0, y: 0, w: floor.w, h: floor.h } }); });
    setFloorId(id); setSel(null);
  }
  // cut a room in two along a line; the original keeps its id (and later its learning), the new half gets an archway to it
  function split(roomId, a, b) {
    const r = fp.rooms.find(x => x.id === roomId);
    if (!r) return;
    const dx = b[0] - a[0], dy = b[1] - a[1], k = 1000;   // the line runs on across the whole room
    const cut = splitPolygon(r.points, [a[0] - dx * k, a[1] - dy * k], [b[0] + dx * k, b[1] + dy * k]);
    if (!cut) { say("That line doesn't cut the room in two. Click on one wall, then the wall opposite.", true); return; }
    const [one, two, [c0, c1]] = cut;
    const id = newId("r");
    let name = `${r.name} 2`, i = 2;
    while (fp.rooms.some(x => x.name === name)) name = `${r.name} ${++i}`;
    const dist = (o, h) => Math.min(...h.map((q, j) => { const n = h[(j + 1) % h.length], ex = n[0] - q[0], ey = n[1] - q[1];
      const t = Math.max(0, Math.min(1, ((o.x - q[0]) * ex + (o.y - q[1]) * ey) / ((ex * ex + ey * ey) || 1))); return Math.hypot(o.x - q[0] - t * ex, o.y - q[1] - t * ey); }));
    edit(p => {
      const x = p.rooms.find(y => y.id === roomId);
      x.points = one;
      p.rooms.push({ ...JSON.parse(JSON.stringify(x)), id, name, points: two, color: ROOM_COLORS[(ROOM_COLORS.indexOf(x.color) + 3) % ROOM_COLORS.length] });
      // openings to other rooms go with whichever half they now touch
      for (const o of p.openings) if (o.rooms.includes(roomId) && dist(o, two) < dist(o, one)) o.rooms = o.rooms.map(y => (y === roomId ? id : y));
      p.openings.push({ id: newId("o"), type: "arch", floor: x.floor, x: round((c0[0] + c1[0]) / 2), y: round((c0[1] + c1[1]) / 2), rooms: [roomId, id] });
      settleAll(p);
    });
    setSel({ kind: "room", id });
    say(`Split in two: ${r.name} and ${name}, with an archway between them. Change it to a door, or move it, if that's wrong.`);
  }
  // the side panel shows what was just selected (it can still be switched back to Devices)
  useEffect(() => { if (sel) setSide("inspect"); }, [sel && sel.kind, sel && sel.id]);
  // the floorplan picture card: shown by itself on an empty floor (until closed), and again from Picture
  const [card, setCard] = useState({});
  // what the plan shows, so it isn't crowded while drawing; kept in the driver's settings (Composer's tab doesn't
  // keep page storage), lights and sensors as device and name, device only or name only
  const [show, setShowState] = useState(() => ({ names: true, doors: true, lights: true, sensors: true, av: true, control: true, ...((props.data && props.data.settings.setup.show) || {}) }));
  const setShow = fn => setShowState(x => {
    const n = typeof fn === "function" ? fn(x) : fn;
    api("/api/settings", { method: "PUT", body: { setup: { show: n } } }).catch(() => {});
    return n;
  });
  useEffect(() => {   // placing a light or sensor shows that kind again, so it doesn't vanish when it's dropped
    if (typeof tool === "object" && tool.place) { const k = showKindOf(tool.place); if (!show[k]) setShow(x => ({ ...x, [k]: "both" })); }
  }, [tool]);
  const setKind = (k, v) => { setShow(x => ({ ...x, [k]: v })); if (!v && sel && sel.kind === "device" && showKindOf(sel.id) === k) setSel(null); };
  const toggle = k => setKind(k, !show[k]);
  const empty = !images[floor.id] && !fp.rooms.some(r => r.floor === floor.id);
  const showCard = tool === "select" && (card[floor.id] === "open" || (empty && card[floor.id] !== "closed"));
  return <div className="plan-section">
    <div className="floors" role="tablist">
      {fp.floors.map(f => <button key={f.id} role="tab" type="button" aria-selected={f.id === floor.id} onClick={() => { setFloorId(f.id); setSel(null); }}>{f.name}</button>)}
      {fp.floors.length < 8 && <button type="button" className="add" onClick={addFloor} title="Add a floor">+ Floor</button>}
      <span className="grow" />
      <div className="showhide" role="group" aria-label="Show on the plan">
        <button type="button" className="btn small" aria-pressed={show.names} onClick={() => toggle("names")}
          data-tip={show.names ? "Hide the room names (the lights' and sensors' names are under the arrows beside Lights and Sensors)" : "Show the room names again"}>
          <svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><path d="M3 4h10M8 4v9" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg>Names</button>
        <button type="button" className="btn small" aria-pressed={show.doors} onClick={() => toggle("doors")}
          data-tip={show.doors ? "Hide the doors, archways, stairs and open-plan joins" : "Show the doors, archways and stairs again"}>
          <svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><path d="M3 13h10M4 13V4M4 4a9 9 0 019 9" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" /></svg>Doors</button>
        <ShowSplit label="Lights" value={show.lights} onChange={v => setKind("lights", v)}
          tip={"Show or hide the lights and extract fans; the arrow chooses the device and its name, the device only, or its name only"}
          icon={<svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><circle cx="8" cy="8" r="4.5" fill={show.lights ? "var(--lamp)" : "none"} stroke="var(--lamp)" strokeWidth="1.6" /></svg>} />
        <ShowSplit label="Sensors" value={show.sensors} onChange={v => setKind("sensors", v)}
          tip={"Show or hide the motion and contact sensors; the arrow chooses the sensor and its name, the sensor only, or its name only"}
          icon={<svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><rect x="3" y="3" width="10" height="10" rx="2.5" fill={show.sensors ? "var(--motion)" : "none"} stroke="var(--motion)" strokeWidth="1.6" /></svg>} />
        <button type="button" className="btn small" aria-pressed={show.av} onClick={() => toggle("av")}
          data-tip={show.av ? "Hide each room's TV and speaker (lit while its audio or video is on)" : "Show each room's TV and speaker again"}>
          <svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><rect x="2.5" y="3.5" width="11" height="7.5" rx="1.2" fill={show.av ? "var(--av)" : "none"} stroke="var(--av)" strokeWidth="1.6" /><path d="M5.5 13.5h5" stroke="var(--av)" strokeWidth="1.6" strokeLinecap="round" /></svg>AV</button>
        <ShowSplit label="Control" value={show.control} onChange={v => setKind("control", v)} modes={CTL_MODES} norm={ctlMode} what="How each room's automatic control is shown"
          tip={"Show or hide whether each room is under automatic control, on its name (green: active; red and hatched: disabled; amber: the whole home is off); the arrow chooses the name in a pill, or a dot and a caption"}
          icon={<svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><rect x="1.5" y="4" width="13" height="8" rx="4" fill={show.control ? "var(--ok)" : "none"} stroke="var(--ok)" strokeWidth="1.6" /></svg>} />
      </div>
      <button type="button" className="btn small" aria-pressed={showCard} data-tip="Add, change or remove this floor's floorplan picture, set its scale, or find the rooms in it."
        onClick={() => { setTool("select"); setCard(c => ({ ...c, [floor.id]: showCard ? "closed" : "open" })); }}>Picture</button>
      <button type="button" className="btn small" onClick={() => window.dispatchEvent(new CustomEvent("io-zoom", { detail: 1 / 1.25 }))} aria-label="Zoom out" data-tip="Zoom out (or the mouse wheel)">−</button>
      <button type="button" className="btn small" onClick={() => window.dispatchEvent(new Event("io-fit"))} data-tip="Show the whole floor">Fit</button>
      <button type="button" className="btn small" onClick={() => window.dispatchEvent(new CustomEvent("io-zoom", { detail: 1.25 }))} aria-label="Zoom in" data-tip="Zoom in (or the mouse wheel)">+</button>
    </div>
    <div className="plan-body">
      <div className="tools" role="toolbar" aria-label="Drawing tools">
        {TOOLS.map(([id, label, key]) => <button key={id} type="button" aria-pressed={tool === id} onClick={() => setTool(id)} aria-label={`${label} (${key})`} data-tool={id}
          data-tip={`${label}  ·  key ${key}\n${TOOL_TIPS[id]}`} data-tip-side="right">
          <ToolIcon id={id} /><span>{label}</span></button>)}
      </div>
      <div className="plan-stage">
        <Plan fp={fp} floorId={floor.id} devices={devices} live={live} sel={sel} setSel={setSel} tool={tool} setTool={setTool}
          edit={edit} begin={begin} preview={preview} end={end} snap={snap} image={images[floor.id]} onNotice={t => say(t)}
          onMeasure={(a, b) => setSheet({ kind: "measure", a, b, floorId: floor.id })} onSplit={split} show={show} idlePulse={idlePulse} />
        {(() => {
          // what's hidden (just the kinds turned off, whatever mode lights and sensors are shown in)
          const parts = [["names", "room names"], ["doors", "doors"], ["lights", "lights"], ["sensors", "sensors"], ["av", "TVs and speakers"], ["control", "automatic control"]].filter(([k]) => !show[k]).map(x => x[1]);
          return parts.length ? <div className="hidden-note">Hidden: {parts.join(", ")}</div> : null;
        })()}
        {showCard && <PictureCard floor={floor} image={images[floor.id]} close={() => setCard(c => ({ ...c, [floor.id]: "closed" }))}
          go={(ev, after) => { setCard(c => ({ ...c, [floor.id]: "closed" })); setSel(null); setSide("inspect"); setTimeout(() => { if (ev) window.dispatchEvent(new Event(ev)); if (after) after(); }, 50); }}
          measure={() => { setCard(c => ({ ...c, [floor.id]: "closed" })); setTool("measure"); }} />}
      </div>
      <div className="side">
        <div className="subtabs" role="tablist">
          <button type="button" role="tab" aria-selected={side === "devices"} onClick={() => setSide("devices")}>Devices</button>
          <button type="button" role="tab" aria-selected={side === "inspect"} onClick={() => setSide("inspect")}>{sel ? "Selected" : "Floor"}</button>
        </div>
        {side === "devices" ? <DevicePalette {...props} /> : <Inspector {...props} />}
      </div>
    </div>
  </div>;
}


// Start a floor from a picture, or change the picture it has. Closing it (or Esc) leaves the floor to draw by hand.
function PictureCard({ floor, image, close, go, measure }) {
  const [sure, setSure] = useState(false);
  useEffect(() => { const k = e => e.key === "Escape" && close(); window.addEventListener("keydown", k); return () => window.removeEventListener("keydown", k); }, []);
  const findRooms = () => go(null, () => { const el = document.querySelector(".findrooms"); if (el) el.scrollIntoView({ behavior: "smooth", block: "start" }); });
  return <div className="empty-start" role="dialog" aria-label={`Floorplan picture for ${floor.name}`}>
    <button type="button" className="card-close" onClick={close} aria-label="Close" title="Close (Esc)">×</button>
    {image ? <>
      <h3>{floor.name}: floorplan picture</h3>
      <img src={image} alt="" className="card-thumb" />
      <p>Replace or remove the picture, set its scale from a wall you know, or find the rooms in it again.</p>
      <div className="row">
        <button type="button" className="btn primary small" onClick={() => go("io-pick-picture")}>Replace picture</button>
        <button type="button" className="btn small" onClick={measure}>Set the scale</button>
        <button type="button" className="btn small" onClick={findRooms}>Find rooms…</button>
        <button type="button" className="btn small danger" onClick={() => setSure(true)}>Remove picture…</button>
      </div>
      {sure && <div className="row confirm"><span>Remove the picture from the controller? The rooms stay. This can't be undone.</span>
        <button type="button" className="btn small" onClick={() => setSure(false)}>Keep it</button>
        <button type="button" className="btn small danger" onClick={() => go("io-drop-picture")}>Remove</button></div>}
    </> : <>
      <h3>Start {floor.name}</h3>
      <p>Add a picture of the floorplan and the driver can find the rooms and doorways in it for you to check. Or draw the rooms yourself with the tools on the left.</p>
      <div className="row">
        <button type="button" className="btn primary" onClick={() => go("io-pick-picture")}>Add a floorplan picture</button>
        <button type="button" className="btn" onClick={close}>Draw it myself</button>
      </div>
    </>}
    <small className="muted">The Picture button above the plan opens this again.</small>
  </div>;
}

function DevicePalette({ fp, devices, live, setTool, tool, setSel, setSide, sel, floor, setFloorId, now }) {
  const placed = new Map(fp.devices.map(d => [devKey(d), d]));
  const [show, setShow] = useState("unplaced");
  const list = Object.values(devices).filter(d => show === "all" || (show === "placed" ? placed.has(devKey(d)) : !placed.has(devKey(d))));
  const group = kind => list.filter(d => d.kind === kind);
  const item = d => {
    const key = devKey(d), p = placed.get(key), l = live[d.id] || {};
    const placing = typeof tool === "object" && tool.place === key;
    return <li key={key} className={placing ? "placing" : ""} draggable onDragStart={e => { e.dataTransfer.setData("text/x-io-device", key); e.dataTransfer.effectAllowed = "copy"; }}>
      <span className={"state " + d.kind + (d.kind === "light" ? ((l.level || 0) > 0 ? " on" : "") : d.kind === "contact" ? (l.open ? " on" : "") : d.kind === "fan" ? (l.on ? " on" : "") : (l.motion ? " on" : ""))} />
      <span className="name"><b>{d.name}</b><small>{d.room_name || "No room in the project"}{d.kind === "light" ? ` · ${l.level ?? "–"}%`
        : d.kind === "contact" ? (l.seen ? (l.open ? " · open" : ` · closed${l.t ? " " + ago(l.t, now) : ""}`) : " · not heard yet")
        : d.kind === "fan" ? (l.seen ? (l.on ? " · running" : " · off") : " · not heard yet")
        : l.motion ? " · motion" : l.seen ? ` · clear${l.t ? " " + ago(l.t, now) : ""}` : " · not heard yet"}</small></span>
      {p ? <button type="button" className="btn small" onClick={() => { setFloorId(p.floor); setSel({ kind: "device", id: key }); }}>Show</button>
        : <button type="button" className="btn small" aria-pressed={placing} onClick={() => setTool(placing ? "select" : { place: key })}>{placing ? "Cancel" : "Place"}</button>}
    </li>;
  };
  const counts = { light: Object.values(devices).filter(d => d.kind === "light"), sensor: Object.values(devices).filter(d => d.kind === "sensor"), contact: Object.values(devices).filter(d => d.kind === "contact"), fan: Object.values(devices).filter(d => d.kind === "fan") };
  return <div className="palette">
    <div className="seg small" role="group" aria-label="Which devices">
      <button type="button" aria-pressed={show === "unplaced"} onClick={() => setShow("unplaced")}>Not placed</button>
      <button type="button" aria-pressed={show === "placed"} onClick={() => setShow("placed")} data-tip="The lights and sensors already on the plan: Show finds one on its floor">Placed</button>
      <button type="button" aria-pressed={show === "all"} onClick={() => setShow("all")}>All</button>
    </div>
    <p className="hint">{show === "placed" ? "The lights and sensors already on the plan. Show takes you to one." : "Drag a device onto the plan, or press Place and click where it is."}</p>
    {[["light", "Lights"], ["sensor", "Motion sensors"], ["contact", "Contact sensors and doors"], ["fan", "Extract fans"]].filter(([kind]) => (kind !== "contact" && kind !== "fan") || counts[kind].length).map(([kind, label]) => <section key={kind}>
      <h3>{label} <span className="muted num">{counts[kind].filter(d => placed.has(devKey(d))).length} of {counts[kind].length} placed</span></h3>
      {group(kind).length ? <ul className="devs">{group(kind).map(item)}</ul>
        : <p className="muted small-note">{show === "placed" ? (kind === "light" ? "No lights placed yet." : kind === "contact" ? "No contact sensors placed yet." : kind === "fan" ? "No extract fans placed yet." : "No motion sensors placed yet.") : counts[kind].length ? "All placed." : kind === "light" ? "No lights found. Add them in the driver's Lights property in Composer." : "No motion sensors found. Add them in the driver's Motion Sensors property in Composer."}</p>}
    </section>)}
  </div>;
}

// minutes as "45 min" or "2 h" / "1 h 30 min"
function mins(v) { return v < 60 ? `${v} min` : v % 60 ? `${Math.floor(v / 60)} h ${v % 60} min` : `${v / 60} h`; }
// the Learned choice of a motion sensor's hold time: what it has learned so far
function holdLearned(h) {
  if (!h) return "Learned";
  if (h.s == null) return `Learned: not known yet (${h.n || 0} of ${h.need || 20} motions)`;
  return `Learned: ${h.s} s${h.s <= 5 ? " (fast)" : ""}`;
}
function Field({ label, children, hint }) { return <label className="f"><span>{label}</span>{children}{hint && <small className="muted">{hint}</small>}</label>; }
function Check({ label, checked, onChange, hint }) {
  return <label className="check"><input type="checkbox" checked={!!checked} onChange={e => onChange(e.target.checked)} /><span>{label}{hint && <small className="muted">{hint}</small>}</span></label>;
}

// ---- automatic control on / off ----
// a change goes to the driver straight away (it isn't part of the floorplan); the plan's live state follows
async function putControl(body, setLive) {
  const c = await api("/api/control", { method: "PUT", body });
  if (setLive) setLive(l => {
    const n = { ...l, "ctl:home": { on: c.enabled } };
    for (const r of arr(c.rooms)) n[`ctl:${r.id}`] = { on: r.on, why: r.why || undefined };
    return n;
  });
  return c;
}
function Sw({ on, held, disabled, label, onClick }) {
  return <button type="button" role="switch" aria-checked={!!on} aria-label={label} disabled={disabled} className={"sw" + (on ? " on" : "") + (held ? " held" : "")} onClick={onClick}><i /></button>;
}
const ctlText = c => !c ? "–" : c.on ? "Active" : c.why === "home" ? "Held off: the whole home is off" : "Disabled";
// Light ahead (Auto mode): how readily the room is lit before anyone reaches it. The slider is a chance: at 100 the
// room is lit when 10% of walks from the room next door come here, at 0 only once someone is in it. Not set: the
// home's Prediction Confidence. The same mapping as lib/shadow.lua SH.threshold.
const aheadChance = (a, conf) => a == null ? conf / 100 : a <= 0 ? null : 1 - 0.9 * Math.min(100, a) / 100;
const aheadSlider = conf => Math.round((1 - conf / 100) / 0.9 * 100);
function LightAheadField({ r, set, conf }) {
  const own = r.ahead != null;
  const v = own ? r.ahead : aheadSlider(conf);
  const p = aheadChance(own ? r.ahead : null, conf);
  const text = p == null ? "Only once someone is in the room"
    : `Lit ahead when ${Math.round(p * 100)}% or more of walks from the room next door come here`;
  return <div className="f"><span>Light ahead</span>
    <input type="range" min="0" max="100" step="5" value={v} aria-label="Light ahead" onChange={e => set("ahead", Number(e.target.value))} />
    <div className="range-ends muted"><span>In the room only</span><span>Whenever they might come here</span></div>
    <small>{text}{own ? "" : ` (the home's setting, Prediction Confidence ${conf}%)`}.</small>
    {own && <button type="button" className="btn small" onClick={() => set("ahead", null)}>Use the home's setting</button>}
    <small className="muted">In Auto mode, the room's lights come on at the path level before anyone reaches it, so they walk into a lit room. Further right, it lights the room on a weaker hunch, and lights more rooms that nobody then walks into. If it guessed wrong, the lights go off again once they've gone another way, or after the Path Timeout. At the far left the lights only come on once someone is in.</small>
  </div>;
}

// Auto mode, room by room: what it may do here, and the night mode and after-dark rules (lib/auto.lua)
const AUTOMATION = [["full", "Full: on and off"], ["off_only", "Off only: turns lights off, never on"], ["on_only", "On only: turns lights on, never off"], ["none", "None"]];
function AutoRoomFields({ r, set }) {
  const byType = (v, dflt) => v == null ? "" : v ? "yes" : "no";
  const pick = v => v === "" ? null : v === "yes";
  return <>
    <Field label="Automation" hint="What Auto mode may do in this room. Off only suits a room where people like to choose their own lights but forget them.">
      <select value={r.automation || "full"} onChange={e => set("automation", e.target.value)}>{AUTOMATION.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></Field>
    <Check label="Vacancy applies to all lights" checked={r.vacancy_all === true} onChange={v => set("vacancy_all", v)}
      hint="When the room empties, turn off every light in it, not only the ones the driver turned on." />
    <Field label="Night mode" hint="At night (the Night and Late bands) the lights aren't turned on automatically: only the dim path light ahead. Lights a person turned on are never turned off at a vacancy. Bedrooms are night mode rooms unless set.">
      <select value={byType(r.night)} onChange={e => set("night", pick(e.target.value))}>
        <option value="">{r.type === "bedroom" ? "On (a bedroom)" : "Off (not a bedroom)"}</option><option value="yes">On</option><option value="no">Off</option></select></Field>
    <Field label="Turned dark by hand" hint="When someone turns every light in this room off while it's occupied. Lights back on: the room counts as empty straight away, so the next motion there (after the Manual Off Delay) turns its lights on again. Stay dark: it stays occupied and dark until it empties, for someone who turned the lights off to sleep or watch a film. Bedrooms stay dark unless set.">
      <select value={byType(r.dark_ends)} onChange={e => set("dark_ends", pick(e.target.value))}>
        <option value="">{r.type === "bedroom" ? "Stay dark until empty (a bedroom)" : "Lights back on at the next motion"}</option><option value="yes">Lights back on at the next motion</option><option value="no">Stay dark until empty</option></select></Field>
    <Field label="Only after dark" hint="Nothing is turned on here between sunrise and sunset (the Latitude and Longitude properties; without them, the evening to early-morning bands). Outside rooms are after dark only unless set.">
      <select value={byType(r.after_dark)} onChange={e => set("after_dark", pick(e.target.value))}>
        <option value="">{r.type === "outside" ? "Yes (outside)" : "No (indoors)"}</option><option value="yes">Yes</option><option value="no">No</option></select></Field>
  </>;
}

function RoomControlField({ r, c, setLive, say, saved }) {
  const [busy, setBusy] = useState(false);
  const own = c ? !(c.on === false && c.why === "room") : true;
  return <div className="f"><span>Automatic control</span>
    <div className="switch-row"><b className={c && c.on ? "ok" : c && c.why === "home" ? "warn" : "err"}>{saved ? ctlText(c) : "Save the plan first"}</b>
      <Sw on={own} held={own && c && !c.on} disabled={busy || !saved || !c} label={`Automatic control in ${r.name}`}
        onClick={async () => { setBusy(true); try { await putControl({ room: r.id, on: !own }, setLive); } catch (e) { say(e.message, true); } finally { setBusy(false); } }} /></div>
    <small className="muted">Off: the driver leaves this room alone (it still learns). Also from keypads, programming, the Control button on touchscreens, and the schedule (Control page).</small></div>;
}

const DAY_NAMES = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const newEntryId = () => "s" + Math.random().toString(36).slice(2, 9);
function ControlSection({ fp, setLive, say, dirty }) {
  const [c, setC] = useState(null);
  const [sched, setSched] = useState(null);
  const [busy, setBusy] = useState(false);
  const load = async () => { const x = await api("/api/control"); setC(x); return x; };
  useEffect(() => { load().then(x => setSched(arr(x.schedule).map(e => ({ ...e, days: arr(e.days), rooms: arr(e.rooms) })))).catch(e => say(e.message, true)); }, []);
  useEffect(() => { const t = setInterval(() => { if (!document.hidden) load().catch(() => {}); }, 5000); return () => clearInterval(t); }, []);
  if (!c || !sched) return <div className="pad"><p className="muted">Loading…</p></div>;
  const change = async body => { setBusy(true); try { setC(await putControl(body, setLive)); } catch (e) { say(e.message, true); } finally { setBusy(false); } };
  const schedDirty = JSON.stringify(sched) !== JSON.stringify(arr(c.schedule).map(e => ({ ...e, days: arr(e.days), rooms: arr(e.rooms) })));
  const setE = (i, k, v) => setSched(l => l.map((e, j) => (j === i ? { ...e, [k]: v } : e)));
  const saveSched = async () => {
    setBusy(true);
    try { const x = await api("/api/control/schedule", { method: "PUT", body: { schedule: sched } }); setC(x); setSched(arr(x.schedule).map(e => ({ ...e, days: arr(e.days), rooms: arr(e.rooms) }))); say("Schedule saved."); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  };
  const nextOf = id => { const n = arr(c.next).find(x => x.id === id); return n ? new Date(n.t * 1000).toLocaleString(undefined, { weekday: "short", hour: "2-digit", minute: "2-digit" }) : "–"; };
  const roomName = id => (arr(c.rooms).find(r => r.id === id) || {}).name || id;
  const led = h => `#${h || "000000"}`;
  return <div className="pad stack">
    <Head title="Automatic control">Turn the driver's control of each room on and off: here, from keypad buttons, from programming, from the Intelligent Occupancy Control button on touchscreens and in the app, or on a schedule. A room that is off is left alone (the driver goes on learning there). The floorplan shows it on each room's name: green where control is active, red and hatched where it's disabled, amber where the whole home is off (as a pill round the name, or a dot and a caption under it: choose with the arrow beside Control).</Head>
    {dirty && <div className="banner warn">Rooms you've added since the last save appear here once the floorplan is saved.</div>}
    <div className="card">
      <div className="switch-row"><div><h2>Whole home</h2><p className="muted">{c.enabled ? "On: rooms that are on are controlled." : "Off: no room is controlled, whatever its own switch says."}</p></div>
        <Sw on={c.enabled} disabled={busy} label="Whole home" onClick={() => change({ enabled: !c.enabled })} /></div>
    </div>
    <div className="card table-card">
      <h2>Rooms</h2>
      {arr(c.rooms).length === 0 ? <p className="muted">No rooms yet.</p> :
        <table><thead><tr><th>Room</th><th>Now</th><th>On</th><th>Keypad connections (Enable, Disable, Toggle)</th></tr></thead>
          <tbody>{arr(c.rooms).map(r => {
            const k = arr(c.keypads).find(x => x.room === r.id);
            return <tr key={r.id}>
              <td>{r.name}</td>
              <td><span className={"state ctl " + (r.on ? "on" : r.why === "home" ? "home" : "off")} /> {r.on ? "Active" : r.why === "home" ? "Held off (whole home)" : "Disabled"}</td>
              <td><Sw on={r.own} held={r.own && !r.on} disabled={busy} label={`Automatic control in ${r.name}`} onClick={() => change({ room: r.id, on: !r.own })} /></td>
              <td className="num muted">{k ? `${k.enable}, ${k.disable}, ${k.toggle}` : "–"}</td>
            </tr>;
          })}</tbody></table>}
      <div className="row"><button type="button" className="btn small" disabled={busy} onClick={() => change({ rooms: arr(c.rooms).map(r => r.id), on: true })}>All rooms on</button>
        <button type="button" className="btn small" disabled={busy} onClick={() => change({ rooms: arr(c.rooms).map(r => r.id), on: false })}>All rooms off</button></div>
    </div>
    <div className="card table-card sched">
      <h2>Schedule</h2>
      <p className="muted">At each time, on the days ticked, control is turned on or off for the whole home or the rooms chosen. It can still be changed by hand in between; the next entry changes it again. After a restart, an entry missed while the controller was off is caught up, unless control was changed by hand since.</p>
      {sched.length === 0 ? <p className="muted">No schedule entries.</p> :
        <table><thead><tr><th>On</th><th>Time</th><th>Days</th><th>Turn</th><th>For</th><th>Next</th><th /></tr></thead>
          <tbody>{sched.map((e, i) => <tr key={e.id}>
            <td><input type="checkbox" checked={e.on !== false} onChange={x => setE(i, "on", x.target.checked)} aria-label="Entry on" /></td>
            <td><input type="time" value={e.time} onChange={x => setE(i, "time", x.target.value)} aria-label="Time" /></td>
            <td><div className="days">{DAY_NAMES.map((n, d) => <button key={n} type="button" aria-pressed={!!e.days[d]} onClick={() => setE(i, "days", DAY_NAMES.map((_, j) => (j === d ? !e.days[j] : !!e.days[j])))}>{n}</button>)}</div></td>
            <td><select value={e.action} onChange={x => setE(i, "action", x.target.value)} aria-label="Turn"><option value="disable">Off</option><option value="enable">On</option></select></td>
            <td><select value={e.target} onChange={x => setE(i, "target", x.target.value)} aria-label="For"><option value="home">Whole home</option><option value="rooms">Rooms…</option></select>
              {e.target === "rooms" && <div className="rooms-pick">{arr(c.rooms).map(r => <label key={r.id}><input type="checkbox" checked={e.rooms.includes(r.id)}
                onChange={x => setE(i, "rooms", x.target.checked ? [...e.rooms, r.id] : e.rooms.filter(y => y !== r.id))} />{r.name}</label>)}</div>}</td>
            <td className="num muted">{schedDirty ? "" : nextOf(e.id)}</td>
            <td><button type="button" className="btn small danger" onClick={() => setSched(l => l.filter((_, j) => j !== i))}>Remove</button></td>
          </tr>)}</tbody></table>}
      <div className="row">
        <button type="button" className="btn small" onClick={() => setSched(l => [...l, { id: newEntryId(), on: true, time: "23:00", days: [true, true, true, true, true, true, true], action: "disable", target: "home", rooms: [] }])}>Add entry</button>
        <button type="button" className="btn primary small" disabled={busy || !schedDirty} onClick={saveSched}>Save schedule</button>
        {schedDirty && <span className="muted">Not saved yet</span>}
        {!schedDirty && sched.length > 0 && arr(c.next)[0] && <span className="muted">Next: {(sched.find(e => e.id === c.next[0].id) || {}).action === "enable" ? "on" : "off"} for {(() => { const e = sched.find(x => x.id === c.next[0].id); return e ? (e.target === "home" ? "the whole home" : e.rooms.map(roomName).join(", ")) : ""; })()}, {nextOf(c.next[0].id)}</span>}
      </div>
    </div>
    <div className="card">
      <h2>Keypads</h2>
      <p className="muted">On the driver's Connections tab in Composer, bind a keypad button to <b>Whole home: Enable / Disable / Toggle automatic control</b>, or to the same for a room (one set per room, named after it). The button's LED follows the state:</p>
      <ul className="muted">
        <li><span className="swatch-led" style={{ background: led(c.leds.enabled) }} />Enabled LED Color: control is on (Enable and Toggle buttons)</li>
        <li><span className="swatch-led" style={{ background: led(c.leds.disabled) }} />Disabled LED Color: control is off (Disable and Toggle buttons)</li>
        <li><span className="swatch-led" style={{ background: led(c.leds.home_off) }} />Whole Home Off LED Color: a room's Toggle button while the room is on but the whole home is off</li>
        <li><span className="swatch-led" style={{ background: led(c.leds.off) }} />Button Off LED Color: an Enable or Disable button that doesn't match the state</li>
      </ul>
      <p className="muted">Change the colours in the driver's properties in Composer.</p>
    </div>
    <div className="card">
      <h2>Touchscreens and programming</h2>
      <p className="muted">Add the <b>Intelligent Occupancy Control</b> driver for a toggle button on touchscreens and in the app: each press turns control on or off for the room in its Show property (or the whole home), and its icon shows whether control is on. {c.touch.allowed ? "Presses are allowed (Touchscreen Control property)." : "Presses are switched off (Touchscreen Control property)."} The <b>Intelligent Occupancy Floorplan</b> driver's button opens the floorplan, where lights and rooms can be switched by touch.</p>
      <p className="muted">Programming: Enable, Disable or Toggle automatic control for the whole home or a room; the Control Enabled / Disabled and Room Control Enabled / Disabled events; the CONTROL_ENABLED, CONTROL_OFF_ROOMS and LAST_CONTROL_ROOM variables, and <i>&lt;Room&gt; Automatic Control</i> for each room; the "Automatic control is on" conditional.</p>
    </div>
  </div>;
}

// which Control4 room's audio and video this plan room shows (the room of the same name unless chosen)
const AV_KIND = { av: "TV and speakers", video: "TV", audio: "speakers", none: "no TV or speakers connected" };
const normName = s => String(s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
function AvRoomField({ r, set, rooms, listed, a }) {
  const same = rooms.filter(x => normName(x.name) === normName(r.name));
  const auto = same.length === 1 ? same[0] : null;
  const value = r.c4room == null ? "" : String(r.c4room);
  const linked = r.c4room == null ? auto : rooms.find(x => x.id === r.c4room);
  const state = a ? (a.on ? `On${a.tv && a.speaker ? ": TV and speakers" : a.tv ? ": TV" : a.speaker ? ": speakers" : ""}` : a.known ? "Off" : "Not known yet") : null;
  return <div className="f"><span>Control4 room</span>
    <select value={value} onChange={e => set("c4room", e.target.value === "" ? null : Number(e.target.value))}>
      <option value="">{auto ? `Same name (${auto.name})` : same.length > 1 ? "Same name (more than one: choose)" : "Same name (none found)"}</option>
      <option value="0">None: no TV or speakers here</option>
      {rooms.map(x => <option key={x.id} value={x.id}>{x.name}{x.kind && x.kind !== "av" ? ` (${AV_KIND[x.kind]})` : ""}</option>)}
      {r.c4room > 0 && !rooms.some(x => x.id === r.c4room) && <option value={r.c4room}>Room {r.c4room} (not found)</option>}
    </select>
    <small className="muted">{!rooms.length ? (listed ? "No Control4 rooms found in the project." : "The project's rooms couldn't be listed on this controller.")
      : linked ? <>Its audio and video show as a TV and / or speaker in this room, lit while on{linked.kind ? ` (${AV_KIND[linked.kind]})` : ""}.{state && <> Now: <b>{state}</b>.</>}</>
      : "No audio or video shown for this room."}</small></div>;
}

function AvCell({ r, set, rooms, a }) {
  const same = rooms.filter(x => normName(x.name) === normName(r.name));
  return <span className="av-cell">
    <span className={"state av" + (a && a.on ? " on" : "")} title={a ? (a.on ? "On" : "Off") : "Not linked"} />
    <select value={r.c4room == null ? "" : String(r.c4room)} onChange={e => set("c4room", e.target.value === "" ? null : Number(e.target.value))} aria-label="Control4 room">
      <option value="">{same.length === 1 ? `Same name (${same[0].name})` : "Same name (none)"}</option>
      <option value="0">None</option>
      {rooms.map(x => <option key={x.id} value={x.id}>{x.name}</option>)}
    </select></span>;
}

function Inspector(props) {
  const { fp, edit, sel, setSel, devices, live, setLive, floor, remove, now, data, say } = props;
  if (!sel) return <FloorInspector {...props} />;
  if (sel.kind === "room") {
    const r = fp.rooms.find(x => x.id === sel.id);
    if (!r) return <FloorInspector {...props} />;
    const set = (k, v) => edit(p => { p.rooms.find(x => x.id === r.id)[k] = v; });
    const lights = fp.devices.filter(d => d.kind === "light" && (d.room === r.id || arr(d.shared).includes(r.id)));
    const sensors = fp.devices.filter(d => d.kind === "sensor" && arr(d.covers).includes(r.id));
    const fans = fp.devices.filter(d => d.kind === "fan" && d.room === r.id);
    const doors = fp.openings.filter(o => o.rooms.includes(r.id));
    // rooms it joins: through a door, archway or stairs, or open plan (edges that meet)
    const openNext = openPlanPairs(fp.rooms.filter(x => x.floor === r.floor)).filter(x => x.a === r.id || x.b === r.id)
      .map(x => fp.rooms.find(y => y.id === (x.a === r.id ? x.b : x.a))).filter(Boolean);
    const covered = id => fp.devices.some(d => d.kind === "sensor" && arr(d.covers).includes(id));
    const neighbours = [...new Map([...doors.map(o => fp.rooms.find(x => x.id === o.rooms.find(y => y !== r.id))), ...openNext]
      .filter(Boolean).map(x => [x.id, { id: x.id, name: x.name, covered: covered(x.id) }])).values()];
    return <div className="inspect">
      <h3>Room</h3>
      <Field label="Name"><input type="text" value={r.name} maxLength={40} onChange={e => set("name", e.target.value)} /></Field>
      <Field label="Type"><select value={r.type} onChange={e => set("type", e.target.value)}>{ROOM_TYPES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></Field>
      <div className="f"><span>Colour</span><div className="swatches">{ROOM_COLORS.map(c => <button key={c} type="button" style={{ background: c }} aria-label={c} aria-pressed={r.color === c} onClick={() => set("color", c)} />)}</div></div>
      <Check label="Manual only" checked={r.manual_only} onChange={v => set("manual_only", v)} hint="The driver will never control this room's lights, so it needs no sensor." />
      <Check label="Not connected" checked={r.island_ok} onChange={v => set("island_ok", v)} hint="This room really has no way through to the others (a garage reached from outside)." />
      <AvRoomField r={r} set={set} rooms={arr(data && data.c4rooms)} listed={data && data.c4rooms_listed} a={live[`av:${r.id}`]} />
      <RoomControlField r={r} c={live[`ctl:${r.id}`]} setLive={setLive} say={say} saved={!props.dirty || (data.floorplan && arr(data.floorplan.rooms).some(x => x.id === r.id))} />
      <dl className="facts">
        <dt>Corners</dt><dd>{r.points.length}</dd>
        <dt>Lights</dt><dd>{lights.length ? lights.map(d => (devices[devKey(d)] || {}).name || d.id).join(", ") : "None"}</dd>
        {fans.length > 0 && <><dt>Extract fan</dt><dd>{fans.map(d => (devices[devKey(d)] || {}).name || d.id).join(", ")}</dd></>}
        <dt>Covered by</dt><dd>{sensors.length ? sensors.map(d => (devices[devKey(d)] || {}).name || d.id).join(", ") : "No sensor"}</dd>
        <dt>Scenes</dt><dd>{arr(fp.scenes).filter(x => x.room === r.id || arr(x.shared).includes(r.id)).map(x => x.name).join(", ") || "None"}</dd>
        <dt>Openings</dt><dd>{[...doors.map(o => { const other = fp.rooms.find(x => x.id === o.rooms.find(y => y !== r.id)); return `${OPENING_TYPES.find(t => t[0] === o.type)[1]} to ${other ? other.name : "?"}`; }),
          ...openNext.map(x => `Open plan to ${x.name}`)].join(", ") || "None"}</dd>
      </dl>
      {sensors.length > 0 && !r.manual_only && <>
        <Field label="Dwell time" hint="The shortest time this room stays occupied after its last motion, for a room where people sit still (a study, a studio). Learned: as long as people are seen to stay still here.">
          <select value={r.dwell == null ? "" : String(r.dwell)} onChange={e => set("dwell", e.target.value === "" ? null : Number(e.target.value))}>
            <option value="">Learned</option>
            {[...new Set([2, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, ...(r.dwell == null ? [] : [r.dwell])])].sort((a, b) => a - b).map(v => <option key={v} value={String(v)}>{mins(v)}</option>)}
          </select></Field>
        <Check label="Stays occupied until they leave" checked={r.until_exit === true} onChange={v => set("until_exit", v)}
          hint={`${neighbours.length === 1 ? `Its only way out is to ${neighbours[0].name}. ` : neighbours.length ? `It has ${neighbours.length} ways out (${neighbours.map(x => x.name).join(", ")}). ` : ""}Once someone is in, the room stays occupied however still they sit, until they're seen walking out: motion in a room next door just after motion in here, or its door opening. Motion next door while this room has been still is someone else. After they walk out it empties on its usual time.`} />
        {r.until_exit === true && <Field label="But no longer than" hint="In case they left without being seen (the sensor in here missed them on the way out).">
          <select value={String(r.exit_max || 240)} onChange={e => set("exit_max", Number(e.target.value))}>
            {[...new Set([30, 60, 120, 180, 240, 360, 480, 720, r.exit_max || 240])].sort((a, b) => a - b).map(v => <option key={v} value={String(v)}>{mins(v)}</option>)}
          </select></Field>}
      </>}
      {fans.length > 0 && !r.manual_only && <>
        <Field label="Dwell time while the fan runs" hint="While its extract fan is running, someone is probably in the shower, out of the motion sensor's sight. The room then stays occupied at least this long after its last motion (in place of its usual time when that is shorter), so the lights stay on.">
          <select value={r.fan_dwell == null ? "" : String(r.fan_dwell)} onChange={e => set("fan_dwell", e.target.value === "" ? null : Number(e.target.value))}>
            <option value="">No longer than usual</option>
            {[...new Set([10, 15, 20, 30, 45, 60, 90, ...(r.fan_dwell == null ? [] : [r.fan_dwell])])].sort((a, b) => a - b).map(v => <option key={v} value={String(v)}>{mins(v)}</option>)}
          </select></Field>
        <Field label="Fan run-on" hint="In Auto mode, a fan left running once the room is empty is turned off after this long, to clear the steam. Counted from when the room empties (or the fan is turned on in an empty room). Not while automation is paused, or when the room's automatic control is off or its Automation is On only or None. The driver never turns a fan on.">
          <select value={r.fan_runon == null ? "" : String(r.fan_runon)} onChange={e => set("fan_runon", e.target.value === "" ? null : Number(e.target.value))}>
            <option value="">Never: leave it to the fan</option>
            {[...new Set([5, 10, 15, 20, 30, 45, 60, ...(r.fan_runon == null ? [] : [r.fan_runon])])].sort((a, b) => a - b).map(v => <option key={v} value={String(v)}>{mins(v)}</option>)}
          </select></Field>
      </>}
      {lights.length > 0 && !r.manual_only && <>
        <LightAheadField r={r} set={set} conf={(data && data.settings && data.settings.auto && data.settings.auto.confidence) || 60} />
        <AutoRoomFields r={r} set={set} />
      </>}
      {!sensors.length && !r.manual_only && <div className="f"><span>Watched through</span>
        <select value={r.via || ""} onChange={e => set("via", e.target.value || null)} className={lights.length && !r.via ? "bad" : ""}>
          <option value="">No neighbouring room</option>
          {neighbours.map(x => <option key={x.id} value={x.id} disabled={!x.covered}>{x.name}{x.covered ? "" : " (no sensor)"}</option>)}
        </select>
        <small className="muted">For a room with no sensor of its own, such as a toilet off the hall: the way in is seen by the room next door. When that room sees someone and this room's light goes on just after, they're in here; when the room next door sees them again, they've come out.</small></div>}
      {sel.corner != null && sel.corner < r.points.length && <div className="livebox">
        <span>Corner {sel.corner + 1} of {r.points.length} selected</span>
        <button type="button" className="btn small danger" disabled={r.points.length <= 3}
          onClick={() => { if (removeCorner(edit, fp, r.id, sel.corner, t => props.say(t))) setSel({ kind: "room", id: r.id }); }}>Remove corner</button>
        {r.points.length <= 3 && <small className="muted">A room needs at least three corners.</small>}
      </div>}
      <div className="f"><span>Name and icons</span>
        <div className="row"><span className="muted">{r.marks && Object.values(r.marks).some(Boolean) ? "Moved by hand" : "In their usual places"}</span>
          {r.marks && Object.values(r.marks).some(Boolean) && <button type="button" className="btn small" onClick={() => set("marks", null)}>Put back</button>}</div>
        <small className="muted">While the room is selected, drag its name (with its control state) or its TV and speaker (the dashed outlines) to move them where they overlap something.</small></div>
      <p className="hint">Drag the room to move it with its lights and sensors. Drag a corner to reshape it, or drag a small dot between corners to add one. To remove a corner, double-click it, or click it and press Delete.</p>
      <div className="row"><button type="button" className="btn small" onClick={() => props.setTool({ split: r.id })}>Split room…</button>
        <button type="button" className="btn danger small" onClick={() => remove(sel)}>Delete room</button></div>
    </div>;
  }
  if (sel.kind === "opening") {
    const o = fp.openings.find(x => x.id === sel.id);
    if (!o) return <FloorInspector {...props} />;
    const set = fn => edit(p => fn(p.openings.find(x => x.id === o.id)));
    const a = fp.rooms.find(x => x.id === o.rooms[0]);
    const others = fp.rooms.filter(x => x.id !== o.rooms[0] && (o.type === "stairs" || x.floor === o.floor));
    const floorName = id => (fp.floors.find(f => f.id === id) || {}).name;
    return <div className="inspect">
      <h3>{OPENING_TYPES.find(t => t[0] === o.type)[1]}</h3>
      <Field label="Type"><select value={o.type} onChange={e => set(x => { x.type = e.target.value; })}>{OPENING_TYPES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></Field>
      <Field label="From"><select value={o.rooms[0]} onChange={e => set(x => { x.rooms[0] = e.target.value; })}>{fp.rooms.filter(x => x.floor === o.floor).map(x => <option key={x.id} value={x.id}>{x.name}</option>)}</select></Field>
      <Field label={o.type === "stairs" ? "Leads to" : "To"} hint={!o.rooms[1] ? "Choose the room these stairs lead to." : null}>
        <select value={o.rooms[1] || ""} onChange={e => set(x => { x.rooms[1] = e.target.value; })} className={!o.rooms[1] ? "bad" : ""}>
          <option value="">Choose a room…</option>
          {others.map(x => <option key={x.id} value={x.id}>{x.name}{x.floor !== o.floor ? ` (${floorName(x.floor)})` : ""}</option>)}
        </select></Field>
      <Field label="Width (m)"><input type="number" min="0.4" max="6" step="0.05" value={openingWidth(o)} onChange={e => { const v = Number(e.target.value); if (v >= 0.4 && v <= 6) set(x => { x.width = v; }); }} /></Field>
      {o.type === "door" && <div className="row">
        <button type="button" className="btn small" onClick={() => set(x => { x.swing = x.swing === -1 ? 1 : -1; })}>Flip swing</button>
        <button type="button" className="btn small" onClick={() => set(x => { x.hinge = x.hinge === -1 ? 1 : -1; })}>Swap hinge</button>
      </div>}
      {o.type === "sliding" && <><div className="row">
        <button type="button" className="btn small" onClick={() => set(x => { x.hinge = x.hinge === -1 ? 1 : -1; })}>Swap side</button>
        <button type="button" className="btn small" onClick={() => set(x => { x.swing = x.swing === -1 ? 1 : -1; })}>Flip panels</button>
      </div>
      <p className="hint">Swap side: which panel slides (the arrow shows the way it opens). Flip panels: which side of the wall the sliding panel runs.</p></>}
      {o.type === "garage" && <><div className="row">
        <button type="button" className="btn small" onClick={() => set(x => { x.swing = x.swing === -1 ? 1 : -1; })}>Flip side</button>
      </div>
      <p className="hint">Flip side: which room the door rolls up into (the dashed outline is the door overhead when open). A garage door to the outside needs a room on the other side, such as a driveway; or mark the garage Not connected. A garage roller or door driver placed on it (Devices: Add a door device) works like a door contact.</p></>}
      <p className="hint">{o.type === "stairs" ? "Stairs join rooms on different floors, so the driver can follow someone up or down." : "People can walk through here, so the driver can predict a move between these rooms."}{a ? "" : ""}</p>
      <button type="button" className="btn danger small" onClick={() => remove(sel)}>Delete</button>
    </div>;
  }
  if (sel.kind === "device") {
    const d = fp.devices.find(x => devKey(x) === sel.id);
    if (!d) return <FloorInspector {...props} />;
    const info = devices[sel.id], l = live[d.id] || {};
    const set = fn => edit(p => { const x = p.devices.find(y => devKey(y) === sel.id); fn(x); settleDevice(p, x); });
    const floorRooms = fp.rooms.filter(r => r.floor === d.floor);
    const roomName = id => (fp.rooms.find(r => r.id === id) || {}).name || "?";
    return <div className="inspect">
      <h3>{d.kind === "light" ? "Light" : d.kind === "contact" ? "Contact sensor" : d.kind === "fan" ? "Extract fan" : "Motion sensor"}</h3>
      <p className="devname"><b>{info ? info.name : `Device ${d.id}`}</b><small className="muted">{info ? `${info.room_name || "No room"} in the project · id ${d.id}` : "Not in this project any more"}</small></p>
      {!info && <p className="err small-note">This device isn't in the project any more. Remove it, or add it back in Composer.</p>}
      {d.kind === "fan" ? <>
        <div className="livebox"><span className={"state fan" + (l.on ? " on" : "")} />
          <span>{!l.seen ? "Not heard from yet" : l.on ? <b>Running</b> : <>Off{l.t ? <> · last change {ago(l.t, now)}</> : null}</>}</span>
          {l.raw !== undefined && <small className="muted num">reports {l.raw}</small>}</div>
        <p className="hint">Turn the fan on and off: it should show Running, then Off, here.</p>
        <Field label="In room"><b className="plain">{d.room ? roomName(d.room) : "Not inside a room"}</b></Field>
        {info && <Field label="Turned off with"><b className="plain num">{info.off_cmd}</b></Field>}
        <p className="hint">Set its dwell time and run-on on the room's panel. Its type and off command are on the Devices page.</p>
        <Check label="Reports running the other way round" checked={d.invert} onChange={v => set(x => { x.invert = v; })} hint="Tick this if it shows Running while the fan is off. Takes effect when you save." />
      </> : d.kind === "contact" ? <>
        <div className="livebox"><span className={"state contact" + (l.open ? " on" : "")} />
          <span>{!l.seen ? "Not heard from yet" : l.open ? <b>Open</b> : <>Closed{l.t ? <> · last change {ago(l.t, now)}</> : null}</>}</span>
          {l.raw !== undefined && <small className="muted num">reports {l.raw}</small>}</div>
        <p className="hint">Open and close its door: it should show Open, then Closed, here.</p>
        <Field label="On door" hint={d.opening ? "Its door opening means someone is going through, from the room they're in to the other side. A room with no motion sensor behind it is watched through this door." : "Not on a door: in a room, its door opening counts like motion there (a pantry, a wardrobe)."}>
          <select value={d.opening || ""} onChange={e => set(x => { x.opening_auto = false; x.opening = e.target.value || null; })}>
            <option value="">None: it's in a room</option>
            {fp.openings.filter(o => o.floor === d.floor).map(o => { const a = fp.rooms.find(r => r.id === o.rooms[0]), b = fp.rooms.find(r => r.id === o.rooms[1]);
              return <option key={o.id} value={o.id}>{OPENING_TYPES.find(t => t[0] === o.type)[1]}: {a ? a.name : "?"} – {b ? b.name : "?"}</option>; })}
          </select></Field>
        {d.opening_auto === false && <button type="button" className="btn small" onClick={() => set(x => { x.opening_auto = true; })}>Use the nearest door</button>}
        {!d.opening && <Field label="In room"><b className="plain">{d.room ? roomName(d.room) : "Not inside a room"}</b></Field>}
        <Check label="Reports open the other way round" checked={d.invert} onChange={v => set(x => { x.invert = v; })} hint="Tick this if it shows Open while the door is shut. Takes effect when you save." />
      </> : d.kind === "light" ? <>
        <div className="livebox"><span className={"state light" + ((l.level || 0) > 0 ? " on" : "")} /><span>Now <b className="num">{l.level ?? "–"}%</b></span></div>
        <Field label="In room">{<b className="plain">{d.room ? roomName(d.room) : "Not inside a room"}</b>}</Field>
        <Field label="Kind of light"><select value={d.light_type} onChange={e => set(x => { x.light_type = e.target.value; })}>{LIGHT_TYPES.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></Field>
        <Check label="Switched by programming" checked={d.programmed === true} onChange={v => set(x => { x.programmed = v; })}
          hint="Tick this for a light your own programming turns on and off, such as a porch light on camera motion or a garden light on a timer. Its changes are logged as programming and never learned from, and the driver leaves it alone. Takes effect when you save." />
        <div className="f"><span>Also lights</span>
          {floorRooms.filter(r => r.id !== d.room).length ? <div className="checks">{floorRooms.filter(r => r.id !== d.room).map(r => <Check key={r.id} label={r.name} checked={arr(d.shared).includes(r.id)}
            onChange={v => set(x => { x.shared = v ? [...arr(x.shared), r.id] : arr(x.shared).filter(y => y !== r.id); })} />)}</div> : <small className="muted">No other rooms on this floor.</small>}
          <small className="muted">Tick the other rooms this light also lights: a landing light that lights the top of the stairs, or a pendant over an open-plan kitchen and dining room. The driver then treats it as one of those rooms' lights too. It learns when people turn it on for them, and in Auto mode it may turn it on for someone in either room (it only turns it off when all of them are empty).</small></div>
      </> : <>
        <div className="livebox"><span className={"state sensor" + (l.motion ? " on" : "")} />
          <span>{l.motion ? <b>Motion now</b> : l.seen ? <>Clear{l.t ? <> · last change {ago(l.t, now)}</> : null}</> : "Not heard from yet"}</span>
          {l.raw !== undefined && <small className="muted num">reports {l.raw}</small>}</div>
        <p className="hint">Walk past the sensor: it should light up here within a second or two.</p>
        <Field label={`Range ${d.radius.toFixed(1)} m`}><input type="range" min="0.5" max="15" step="0.25" value={d.radius} onChange={e => set(x => { x.radius = Number(e.target.value); })} /></Field>
        <Field label={(d.cone ?? 360) >= 360 ? "Sees all round" : `Field of view ${d.cone}°`}><input type="range" min="30" max="360" step="5" value={d.cone ?? 360} onChange={e => set(x => { x.cone = Number(e.target.value); })} /></Field>
        {(d.cone ?? 360) < 360 && <Field label={`Facing ${d.dir || 0}°`}><input type="range" min="0" max="355" step="5" value={d.dir || 0} onChange={e => set(x => { x.dir = Number(e.target.value); })} /></Field>}
        <div className="f"><span>Covers</span>
          {floorRooms.length ? <div className="checks">{floorRooms.map(r => <Check key={r.id} label={r.name} checked={arr(d.covers).includes(r.id)}
            onChange={v => set(x => { x.covers_auto = false; x.covers = v ? [...arr(x.covers), r.id] : arr(x.covers).filter(y => y !== r.id); })} />)}</div> : <small className="muted">Draw rooms first.</small>}
          <small className="muted">{d.covers_auto !== false ? "Worked out from the range shown on the plan. It stops at walls: it sees its own room and the rooms open plan to it (edges that touch), not through a wall or a door. Tick rooms by hand if this sensor really sees further, through a doorway that's always open." : "Chosen by hand."}</small>
          {d.covers_auto === false && <button type="button" className="btn small" onClick={() => set(x => { x.covers_auto = true; x.covers = coveredRooms(x, floorRooms); })}>Work it out from the range</button>}</div>
        <Field label="Hold time" hint="How long the sensor keeps showing motion after it last saw someone. Battery sensors often hold for 30 s or more and report nothing new meanwhile; wired lighting and security sensors clear within a few seconds. The driver counts a clear as motion that long before, so rooms empty after the same time whatever their sensors. Learned from how long its motions last; set it by hand if you know it. Takes effect when you save.">
          <select value={d.hold == null ? "" : String(d.hold)} onChange={e => set(x => { x.hold = e.target.value === "" ? null : Number(e.target.value); })}>
            <option value="">{holdLearned(info && info.held)}</option>
            {[...new Set([2, 15, 30, 45, 60, 90, 120, 180, 240, 300, ...(d.hold == null ? [] : [d.hold])])].sort((a, b) => a - b).map(v =>
              <option key={v} value={String(v)}>{v <= 5 ? `Fast: ${v} s (wired lighting or security sensor)` : `${v} s`}</option>)}
          </select></Field>
        <Check label="Reports motion the other way round" checked={d.invert} onChange={v => set(x => { x.invert = v; })} hint="Tick this if the sensor shows motion when nobody is there. Takes effect when you save." />
      </>}
      <button type="button" className="btn danger small" onClick={() => remove(sel)}>Remove from the plan</button>
    </div>;
  }
  return <FloorInspector {...props} />;
}

function FloorInspector({ fp, edit, floor, images, setImages, say, setFloorId, setSheet, setTool }) {
  const set = fn => edit(p => fn(p.floors.find(f => f.id === floor.id)));
  const im = floor.image || {};
  const file = useRef(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => { const f = () => file.current && file.current.click(); window.addEventListener("io-pick-picture", f); return () => window.removeEventListener("io-pick-picture", f); }, []);
  const dropRef = useRef(null);
  dropRef.current = () => drop();
  useEffect(() => { const f = () => dropRef.current(); window.addEventListener("io-drop-picture", f); return () => window.removeEventListener("io-drop-picture", f); }, []);
  async function pick(e) {
    const f = e.target.files && e.target.files[0];
    e.target.value = "";
    if (!f) return;
    setBusy(true);
    try {
      const url = await shrink(f);
      await api(`/api/floorplan/image?floor=${encodeURIComponent(floor.id)}`, { method: "PUT", body: { data: url } });
      setImages(m => ({ ...m, [floor.id]: url }));
      const ratio = await new Promise(ok => { const i = new Image(); i.onload = () => ok(i.height / i.width); i.src = url; });
      set(x => { x.image = { on: true, opacity: 0.5, x: 0, y: 0, w: x.w, h: Math.round(x.w * ratio * 100) / 100 }; x.h = Math.max(x.h, Math.ceil(x.w * ratio)); });
      say("Picture added. Now use Set the scale on one wall you know the length of, then Find rooms.");
    } catch (x) { say("Couldn't add the picture: " + x.message, true); } finally { setBusy(false); }
  }
  async function drop() {
    try { await api(`/api/floorplan/image?floor=${encodeURIComponent(floor.id)}`, { method: "PUT", body: { data: "" } }); } catch (x) {}
    setImages(m => { const n = { ...m }; delete n[floor.id]; return n; });
    set(x => { x.image = { ...x.image, on: false }; });
    say("Picture removed. The rooms drawn over it stay.");
  }
  const rooms = fp.rooms.filter(r => r.floor === floor.id).length;
  function del() {
    setSheet({ kind: "delete-floor", node: <>
      <h3>Delete {floor.name}?</h3>
      <p className="muted">Its {rooms} room{rooms === 1 ? "" : "s"}, openings and placed devices are removed from the plan. You can undo this until you save.</p>
      <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button>
        <button className="btn danger" type="button" onClick={() => {
          setSheet(null);
          const gone = new Set(fp.rooms.filter(r => r.floor === floor.id).map(r => r.id));
          edit(p => { p.floors = p.floors.filter(f => f.id !== floor.id); p.rooms = p.rooms.filter(r => !gone.has(r.id)); p.openings = p.openings.filter(o => o.floor !== floor.id && !o.rooms.some(x => gone.has(x))); p.devices = p.devices.filter(d => d.floor !== floor.id); settleAll(p); });
          setFloorId(fp.floors.find(f => f.id !== floor.id).id);
        }}>Delete floor</button></div></> });
  }
  return <div className="inspect">
    <h3>Floor</h3>
    <Field label="Name"><input type="text" value={floor.name} maxLength={40} onChange={e => set(x => { x.name = e.target.value; })} /></Field>
    <div className="pair">
      <Field label="Width (m)"><input type="number" min="2" max="200" step="0.5" value={floor.w} onChange={e => set(x => { x.w = Math.max(2, Math.min(200, Number(e.target.value) || 2)); })} /></Field>
      <Field label="Depth (m)"><input type="number" min="2" max="200" step="0.5" value={floor.h} onChange={e => set(x => { x.h = Math.max(2, Math.min(200, Number(e.target.value) || 2)); })} /></Field>
    </div>
    <div className="f"><span>Background picture</span>
      <small className="muted">A photo or export of the real plan to trace over. Shrunk to 1600 pixels before it's saved on the controller.</small>
      <div className="row">
        <button type="button" className="btn small" onClick={() => file.current.click()} disabled={busy}>{busy ? "Adding…" : images[floor.id] ? "Replace picture" : "Add picture"}</button>
        {images[floor.id] && <button type="button" className="btn small" onClick={drop}>Remove</button>}
        <input ref={file} type="file" accept="image/png,image/jpeg,image/webp" hidden onChange={pick} />
      </div></div>
    {images[floor.id] && <>
      <Check label="Show the picture" checked={im.on} onChange={v => set(x => { x.image.on = v; })} />
      <Field label={`See-through ${Math.round((1 - im.opacity) * 100)}%`}><input type="range" min="0.1" max="1" step="0.05" value={im.opacity} onChange={e => set(x => { x.image.opacity = Number(e.target.value); })} /></Field>
      <div className="pair">
        <Field label="Picture width (m)"><input type="number" step="0.1" min="0.5" value={im.w} onChange={e => set(x => { const w = Math.max(0.5, Number(e.target.value) || 0.5); x.image.h = Math.round(x.image.h * (w / x.image.w) * 100) / 100; x.image.w = w; })} /></Field>
        <Field label="Left, top (m)"><span className="row tight"><input type="number" step="0.1" value={im.x} onChange={e => set(x => { x.image.x = Number(e.target.value) || 0; })} />
          <input type="number" step="0.1" value={im.y} onChange={e => set(x => { x.image.y = Number(e.target.value) || 0; })} /></span></Field>
      </div>
      <button type="button" className="btn small" onClick={() => setTool("measure")}>Set the scale from a wall…</button>
      <small className="muted">Click both ends of a wall you know the length of, and type its length. The picture (and anything already drawn on it) is resized to match.</small>
      <FindRooms fp={fp} edit={edit} floor={floor} image={images[floor.id]} say={say} />
    </>}
    <Field label="Grid">
      <select value={fp.grid} onChange={e => edit(p => { p.grid = Number(e.target.value); })}>
        {[0.05, 0.1, 0.25, 0.5, 1].map(g => <option key={g} value={g}>{g < 1 ? `${Math.round(g * 100)} cm` : "1 m"}</option>)}
      </select></Field>
    {fp.floors.length > 1 && <button type="button" className="btn danger small" onClick={del}>Delete this floor</button>}
  </div>;
}

// The rooms and doorways the driver can see in the floor's picture, added as ordinary rooms to check and edit
function FindRooms({ fp, edit, floor, image, say }) {
  const [door, setDoor] = useState(0.8);
  const [thin, setThin] = useState(true);
  const [square, setSquare] = useState(true);
  const [replace, setReplace] = useState(true);
  const [busy, setBusy] = useState(false);
  const existing = fp.rooms.filter(r => r.floor === floor.id).length;
  async function run() {
    setBusy(true);
    try {
      const img = await new Promise((ok, fail) => { const i = new Image(); i.onload = () => ok(i); i.onerror = () => fail(new Error("The picture couldn't be read")); i.src = image; });
      // work at about 1.5 cm a pixel (no more than 1400 pixels across), so walls are a few pixels thick
      const im = floor.image;
      const scale = Math.min(1, 1400 / img.width, (im.w / 0.015) / img.width);
      const c = document.createElement("canvas");
      c.width = Math.max(1, Math.round(img.width * scale)); c.height = Math.max(1, Math.round(img.height * scale));
      const g = c.getContext("2d"); g.fillStyle = "#fff"; g.fillRect(0, 0, c.width, c.height); g.drawImage(img, 0, 0, c.width, c.height);
      const px = g.getImageData(0, 0, c.width, c.height);
      const kx = im.w / c.width, ky = im.h / c.height;
      await new Promise(r => setTimeout(r, 30));   // let "Finding…" show
      const found = findRooms(px, { mPerPx: (kx + ky) / 2, door, thin, square });
      if (!found.rooms.length) { say("No rooms found. Check the scale, or try a wider doorway or Ignore thin lines off.", true); return; }
      const g2 = fp.grid || 0.25, fine = Math.min(0.05, g2);
      const toM = ([x, y]) => [round(snapTo(im.x + x * kx, fine)), round(snapTo(im.y + y * ky, fine))];
      edit(p => {
        if (replace) {
          const gone = new Set(p.rooms.filter(r => r.floor === floor.id).map(r => r.id));
          p.rooms = p.rooms.filter(r => !gone.has(r.id));
          p.openings = p.openings.filter(o => !o.rooms.some(x => gone.has(x)));
        }
        let n = p.rooms.length;
        const ids = found.rooms.map(() => newId("r"));
        found.rooms.forEach((r, k) => {
          let name; do { n++; name = `Room ${n}`; } while (p.rooms.some(x => x.name === name));
          p.rooms.push({ id: ids[k], floor: floor.id, name, type: "other", color: ROOM_COLORS[p.rooms.length % ROOM_COLORS.length], points: r.points.map(toM), manual_only: false, island_ok: false });
        });
        for (const o of found.openings) {
          const [x, y] = toM([o.x, o.y]);
          p.openings.push({ id: newId("o"), type: o.width > 1.4 ? "arch" : "door", floor: floor.id, x, y, rooms: [ids[o.a], ids[o.b]], width: round(Math.max(0.6, Math.min(3, o.width))) });
        }
        settleAll(p);
      });
      say(`Found ${found.rooms.length} room${found.rooms.length === 1 ? "" : "s"} and ${found.openings.length} doorway${found.openings.length === 1 ? "" : "s"}. Name them and check their shapes; Undo takes them all away.`);
    } catch (e) { say("Couldn't look for rooms: " + e.message, true); } finally { setBusy(false); }
  }
  return <div className="findrooms">
    <h3>Find rooms in the picture</h3>
    <p className="hint">Works best on a plain plan with dark walls. Set the scale first. Gaps up to the width below are treated as doorways; wider openings join rooms together (use Split room on the result), and a hall narrower than it is lost.</p>
    <Field label="Widest doorway to close (m)"><input type="number" min="0.5" max="2.5" step="0.1" value={door} onChange={e => setDoor(Math.max(0.5, Math.min(2.5, Number(e.target.value) || 0.8)))} /></Field>
    <Check label="Ignore thin lines" checked={thin} onChange={setThin} hint="Furniture, dimensions and hatching drawn in thin lines." />
    <Check label="Square up corners" checked={square} onChange={setSquare} hint="Walls within 12° of level or upright are made exactly so." />
    {existing > 0 && <Check label={`Replace the ${existing} room${existing === 1 ? "" : "s"} already on ${floor.name}`} checked={replace} onChange={setReplace} />}
    <button type="button" className="btn primary small" onClick={run} disabled={busy}>{busy ? "Finding…" : "Find rooms"}</button>
  </div>;
}

// Resize the floor's picture (and what's drawn on it) so the wall just measured is its real length
function MeasureSheet({ a, b, floorId, fp, edit, close, say }) {
  const onPlan = Math.hypot(b[0] - a[0], b[1] - a[1]);
  const [real, setReal] = useState(onPlan.toFixed(2));
  const drawn = fp.rooms.some(r => r.floor === floorId) || fp.devices.some(d => d.floor === floorId);
  const [all, setAll] = useState(drawn);
  function apply() {
    const f = Number(real) / onPlan;
    if (!(f > 0.05 && f < 20)) { say("Type the wall's real length in metres.", true); return; }
    const sx = v => round(a[0] + (v - a[0]) * f), sy = v => round(a[1] + (v - a[1]) * f);
    edit(p => {
      const fl = p.floors.find(x => x.id === floorId);
      const im = fl.image;
      im.x = sx(im.x); im.y = sy(im.y); im.w = round(im.w * f); im.h = round(im.h * f);
      if (all) {
        for (const r of p.rooms) if (r.floor === floorId) r.points = r.points.map(([x, y]) => [sx(x), sy(y)]);
        for (const o of p.openings) if (o.floor === floorId) { o.x = sx(o.x); o.y = sy(o.y); }
        for (const d of p.devices) if (d.floor === floorId) { d.x = sx(d.x); d.y = sy(d.y); }
      }
      // shift everything so the picture starts at the floor's corner, and make the floor big enough for it
      const dx = Math.min(0, im.x), dy = Math.min(0, im.y);
      if (dx || dy) {
        im.x = round(im.x - dx); im.y = round(im.y - dy);
        for (const r of p.rooms) if (r.floor === floorId) r.points = r.points.map(([x, y]) => [round(x - dx), round(y - dy)]);
        for (const o of p.openings) if (o.floor === floorId) { o.x = round(o.x - dx); o.y = round(o.y - dy); }
        for (const d of p.devices) if (d.floor === floorId) { d.x = round(d.x - dx); d.y = round(d.y - dy); }
      }
      fl.w = Math.min(200, Math.max(fl.w, Math.ceil(im.x + im.w)));
      fl.h = Math.min(200, Math.max(fl.h, Math.ceil(im.y + im.h)));
      settleAll(p);
    });
    close();
    window.dispatchEvent(new Event("io-fit"));
    say(`Scale set: the picture is now ${round(fp.floors.find(x => x.id === floorId).image.w * f).toFixed(1)} m wide.`);
  }
  return <>
    <h3>How long is that wall?</h3>
    <p className="muted">It measures {onPlan.toFixed(2)} m on the plan now. Type its real length and the picture is resized to match.</p>
    <Field label="Real length (m)"><input type="number" min="0.1" step="0.01" value={real} autoFocus onChange={e => setReal(e.target.value)} onKeyDown={e => e.key === "Enter" && apply()} /></Field>
    {drawn && <Check label="Resize the rooms and devices on this floor too" checked={all} onChange={setAll} hint="Leave this on if they were drawn over the picture." />}
    <div className="row" style={{ marginTop: 12 }}><button className="btn" type="button" onClick={close}>Cancel</button><button className="btn primary" type="button" onClick={apply}>Set the scale</button></div>
  </>;
}

// make a picture small enough for the controller: at most 1600 px wide, JPEG
function shrink(file) {
  return new Promise((ok, fail) => {
    const r = new FileReader();
    r.onerror = () => fail(new Error("The file couldn't be read"));
    r.onload = () => {
      const img = new Image();
      img.onerror = () => fail(new Error("That isn't a picture this page can read"));
      img.onload = () => {
        let q = 0.72, scale = Math.min(1, 1600 / Math.max(img.width, img.height));
        for (let i = 0; i < 6; i++) {
          const c = document.createElement("canvas");
          c.width = Math.round(img.width * scale); c.height = Math.round(img.height * scale);
          const g = c.getContext("2d"); g.fillStyle = "#fff"; g.fillRect(0, 0, c.width, c.height); g.drawImage(img, 0, 0, c.width, c.height);
          const url = c.toDataURL("image/jpeg", q);
          if (url.length <= 850000) return ok(url);
          q = Math.max(0.4, q - 0.1); scale *= 0.8;
        }
        fail(new Error("The picture is too big even after shrinking it"));
      };
      img.src = r.result;
    };
    r.readAsDataURL(file);
  });
}

// ---------------------------------------------------------------------------------------------------------
// Rooms, Devices, Checks, Settings, Backup
// ---------------------------------------------------------------------------------------------------------
function Head({ title, children }) { return <div className="page-head"><h1>{title}</h1>{children && <p>{children}</p>}</div>; }

function RoomsSection({ fp, edit, devices, setSection, setSel, setFloorId, data, live }) {
  const c4rooms = arr(data && data.c4rooms);
  const show = r => { setFloorId(r.floor); setSel({ kind: "room", id: r.id }); setSection("plan"); };
  return <div className="pad stack">
    <Head title="Rooms">Every room on the plan, with what's in it. Names and types can be changed here too.</Head>
    <div className="card table-card">
      {fp.rooms.length === 0 ? <p className="muted">No rooms yet. Draw them on the Floorplan.</p> :
        <table>
          <thead><tr><th>Room</th><th>Floor</th><th>Type</th><th>Lights</th><th>Sensors</th><th>Openings</th><th>Manual only</th><th>Not connected</th><th>Audio &amp; video (Control4 room)</th><th /></tr></thead>
          <tbody>{fp.rooms.map(r => {
            const set = (k, v) => edit(p => { p.rooms.find(x => x.id === r.id)[k] = v; });
            const lights = fp.devices.filter(d => d.kind === "light" && (d.room === r.id || arr(d.shared).includes(r.id))).length;
            const sensors = fp.devices.filter(d => d.kind === "sensor" && arr(d.covers).includes(r.id)).length;
            const doors = fp.openings.filter(o => o.rooms.includes(r.id)).length;
            return <tr key={r.id}>
              <td><span className="sw" style={{ background: r.color }} /><input type="text" value={r.name} maxLength={40} onChange={e => set("name", e.target.value)} aria-label="Room name" /></td>
              <td>{(fp.floors.find(f => f.id === r.floor) || {}).name}</td>
              <td><select value={r.type} onChange={e => set("type", e.target.value)} aria-label="Room type">{ROOM_TYPES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></td>
              <td className="num">{lights}</td>
              <td className={"num" + (lights && !sensors && !r.manual_only ? " err" : "")}>{sensors}</td>
              <td className="num">{doors}</td>
              <td><input type="checkbox" checked={!!r.manual_only} onChange={e => set("manual_only", e.target.checked)} aria-label="Manual only" /></td>
              <td><input type="checkbox" checked={!!r.island_ok} onChange={e => set("island_ok", e.target.checked)} aria-label="Not connected" /></td>
              <td><AvCell r={r} set={set} rooms={c4rooms} a={live && live[`av:${r.id}`]} /></td>
              <td><button type="button" className="btn small" onClick={() => show(r)}>Show</button></td>
            </tr>;
          })}</tbody>
        </table>}
    </div>
  </div>;
}

function DevicesSection({ fp, devices, live, data, loaded, say, setSection, setSel, setFloorId, now }) {
  const [busy, setBusy] = useState(false);
  const placed = new Map(fp.devices.map(d => [devKey(d), d]));
  const roomName = id => (fp.rooms.find(r => r.id === id) || {}).name;
  async function refresh() {
    setBusy(true);
    try { const s = await api("/api/devices/refresh", { method: "POST" }); loaded(s, true); say(`Found ${arr(s.devices).length} lights and motion sensors.`); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  const missing = fp.devices.filter(d => !devices[devKey(d)]);
  return <div className="pad stack">
    <Head title="Devices">The lights and motion sensors the driver found in the project, and where each one is on the plan. Found using {data.discovery}.</Head>
    <div className="row"><button type="button" className="btn" onClick={refresh} disabled={busy}>{busy ? "Looking…" : "Look for devices again"}</button>
      <span className="muted small-note">Missing one? Add it to the driver's Lights, Motion Sensors or Contact Sensors property in Composer.</span></div>
    {missing.length > 0 && <div className="banner bad">{missing.length} device{missing.length === 1 ? " on the plan isn't" : "s on the plan aren't"} in the project any more: {missing.map(d => d.id).join(", ")}.</div>}
    <DoorDevices data={data} devices={devices} live={live} loaded={loaded} say={say} />
    <FanDevices data={data} devices={devices} live={live} loaded={loaded} say={say} placed={placed} roomName={roomName} />
    {[["light", "Lights"], ["sensor", "Motion sensors"], ["contact", "Contact sensors"]].map(([kind, label]) => {
      const list = Object.values(devices).filter(d => d.kind === kind);
      if (kind === "contact" && !list.length) return null;
      if (kind === "contact") label = "Contact sensors and door devices";
      return <div key={kind} className="card table-card">
        <h2>{label} <span className="muted num">{list.length}</span></h2>
        {list.length === 0 ? <p className="muted">None found.</p> : <table>
          <thead><tr><th>Name</th><th>Project room</th><th>On the plan</th><th>Now</th><th>Variables</th><th>Found by</th><th /></tr></thead>
          <tbody>{list.map(d => {
            const key = devKey(d), p = placed.get(key), l = live[d.id] || {};
            const vars = d.vars || {};
            return <tr key={key}>
              <td><b>{d.name}</b><br /><small className="muted num">id {d.id}</small></td>
              <td>{d.room_name || <span className="muted">–</span>}</td>
              <td>{p ? (p.kind === "light" ? (roomName(p.room) || "Outside any room")
                : p.kind === "contact" ? (p.opening ? (() => { const o = fp.openings.find(x => x.id === p.opening); return o ? `Door: ${o.rooms.map(roomName).join(" – ")}` : "?"; })() : (roomName(p.room) || "Not on a door or in a room"))
                : (arr(p.covers).map(roomName).join(", ") || "Covers no room")) : <span className="muted">Not placed</span>}</td>
              <td className="num">{kind === "light" ? `${l.level ?? "–"}%` : kind === "contact" ? (l.seen ? (l.open ? <b className="motion-word">Open</b> : "Closed") : <span className="muted">Not heard</span>) : l.motion ? <b className="motion-word">Motion</b> : l.seen ? `Clear${l.t ? ", " + ago(l.t, now) : ""}` : <span className="muted">Not heard</span>}</td>
              <td className="num small-note">{Object.entries(vars).map(([k, v]) => `${k} ${v}`).join(", ")}{d.vars_by_name ? "" : " (usual ids)"}</td>
              <td className="small-note">{d.door ? "Door device" : <>{d.found ? "Project" : ""}{d.found && d.selected ? " + " : ""}{d.selected ? "Composer property" : ""}</>}</td>
              <td>{p && <button type="button" className="btn small" onClick={() => { setFloorId(p.floor); setSel({ kind: "device", id: key }); setSection("plan"); }}>Show</button>}</td>
            </tr>;
          })}</tbody>
        </table>}
      </div>;
    })}
  </div>;
}

// Door devices: any other driver in the project (a door or garage Experience button, a lock) whose variable says
// whether it's open. Chosen here; the driver then treats each one as a contact sensor.
const DOOR_WORDS = /^(open|opened|opening|closed|close|closing|shut|up|down|0|1|true|false|secure|secured)$/i;
function guessVar(vars) {
  let best = null, bestScore = 0;
  for (const v of vars) {
    let s = 0;
    if (/door/i.test(v.name)) s += 3;
    if (/garage|contact|open|closed|position/i.test(v.name)) s += 2;
    if (/state|status/i.test(v.name)) s += 2;
    if (DOOR_WORDS.test(String(v.value).trim())) s += 3;
    if (/lock|battery|menu|room_selected|icon|url|time|name|version/i.test(v.name)) s -= 4;
    if (s > bestScore) { best = v; bestScore = s; }
  }
  return best;
}
function DoorDevices({ data, devices, live, loaded, say }) {
  const doors = arr(data.settings.doors);
  const [step, setStep] = useState(null);     // null | { list } | { dev, vars, pick }
  const [q, setQ] = useState("");
  const [busy, setBusy] = useState(false);
  async function save(list, msg) {
    setBusy(true);
    try { const s = await api("/api/doors", { method: "PUT", body: { doors: list } }); loaded(s, true); say(msg); setStep(null); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  async function open() {
    setBusy(true);
    try { const r = await api("/api/project/devices"); setStep({ list: arr(r.devices), can: r.can_list }); setQ(""); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  async function choose(dev) {
    setBusy(true);
    try { const r = await api(`/api/project/vars?id=${dev.id}`); const vars = arr(r.vars); const g = guessVar(vars); setStep({ dev, vars, pick: g ? g.name : null, guessed: !!g }); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const shown = step && step.list ? step.list.filter(d => words.every(w => `${d.name} ${d.room || ""} ${d.driver || ""}`.toLowerCase().includes(w))).slice(0, 200) : [];
  return <div className="card table-card">
    <h2>Door devices <span className="muted num">{doors.length}</span></h2>
    <p className="muted">Doors run by other drivers, such as a garage door or front door Experience button (door_autolock.c4z and similar). Choose the device and the variable that says whether it's open. Each one then works like a contact sensor: place it on its door on the plan.</p>
    {doors.length > 0 && <table>
      <thead><tr><th>Device</th><th>Variable</th><th>Now</th><th /></tr></thead>
      <tbody>{doors.map(x => {
        const d = devices[`${x.id}:contact`] || {}, l = live[x.id] || {};
        return <tr key={x.id}>
          <td><b>{d.name || x.name || `Device ${x.id}`}</b><br /><small className="muted num">id {x.id}</small></td>
          <td className="num">{x.var}{d.vars && d.vars.state == null ? <small className="bad-word"> not found on the device</small> : null}</td>
          <td className="num">{l.seen ? <>{l.open ? <b className="motion-word">Open</b> : "Closed"} <small className="muted">reports {l.raw}</small></> : <span className="muted">Not heard</span>}</td>
          <td><button type="button" className="btn small" disabled={busy} onClick={() => save(doors.filter(y => y.id !== x.id), "Door device removed.")}>Remove</button></td>
        </tr>;
      })}</tbody>
    </table>}
    {!step && <div className="row"><button type="button" className="btn" onClick={open} disabled={busy}>{busy ? "Looking…" : "Add a door device"}</button></div>}
    {step && step.list && <div className="stack">
      {!step.can && <div className="banner bad">This controller can't list its devices for the driver (it needs OS 3 or later).</div>}
      <div className="row"><input type="search" placeholder="Search by name, room or driver file" value={q} onChange={e => setQ(e.target.value)} autoFocus style={{ flex: 1 }} />
        <button type="button" className="btn small" onClick={() => setStep(null)}>Cancel</button></div>
      <div className="pick-list"><table><thead><tr><th>Device</th><th>Room</th><th>Driver</th><th /></tr></thead>
        <tbody>{shown.map(d => <tr key={d.id}><td><b>{d.name}</b></td><td>{d.room || <span className="muted">–</span>}</td><td className="num small-note">{d.driver || ""}</td>
          <td><button type="button" className="btn small" disabled={busy} onClick={() => choose(d)}>Choose</button></td></tr>)}</tbody></table>
        {!shown.length && <p className="muted">No devices match.</p>}</div>
    </div>}
    {step && step.dev && <div className="stack">
      <p><b>{step.dev.name}</b> <span className="muted">{step.dev.driver}</span>. {step.vars.length ? (step.guessed ? "The variable that looks right is picked. Open and close the door, press Read again, and check its value changes." : "Pick the variable that changes when the door opens and closes.") : ""}</p>
      {step.vars.length ? <table><thead><tr><th /><th>Variable</th><th>Now</th></tr></thead>
        <tbody>{step.vars.map(v => <tr key={v.id} onClick={() => setStep(s => ({ ...s, pick: v.name }))} style={{ cursor: "pointer" }}>
          <td><input type="radio" name="doorvar" checked={step.pick === v.name} onChange={() => setStep(s => ({ ...s, pick: v.name }))} /></td>
          <td className="num">{v.name} <small className="muted">id {v.id}</small></td><td className="num">{v.value}</td></tr>)}</tbody></table>
        : <div className="banner bad">This device shares no variables with other drivers, so its state can't be watched. If its door has its own contact sensor, add that instead (the Contact Sensors property).</div>}
      <div className="row">
        <button type="button" className="btn primary" disabled={busy || !step.pick} onClick={() => save([...doors.filter(y => y.id !== step.dev.id), { id: step.dev.id, var: step.pick, name: step.dev.name }], `${step.dev.name} added. Place it on its door on the plan.`)}>Add</button>
        <button type="button" className="btn" disabled={busy} onClick={() => choose(step.dev)}>Read again</button>
        <button type="button" className="btn" onClick={open} disabled={busy}>Back</button>
        <button type="button" className="btn" onClick={() => setStep(null)}>Cancel</button>
      </div>
      <small className="muted">Open counts as: open, opened, opening, up, 0 or false. Closed: closed, shut, down, secure, 1 or true. If it shows the wrong way round, tick Reports open the other way round on its panel.</small>
    </div>}
  </div>;
}

// Extract fans (0.6.0): a light driver, fan relay or fan Experience button, the variable that says it's running and
// the command that turns it off. Placed in its room on the plan; the room's panel sets the fan dwell and run-on.
const FAN_TYPES = [["light", "Light driver", "OFF"], ["relay", "Fan relay", "OPEN"], ["button", "Fan Experience button", "OFF"]];
function guessFanType(dev) {
  const f = `${dev.driver || ""} ${dev.kind || ""}`.toLowerCase();
  return dev.kind === "light" || /light|dimmer|switch/.test(f) ? "light" : /relay/.test(f) ? "relay" : "button";
}
function guessFanVar(vars, type) {
  const by = n => vars.find(v => v.name === n);
  if (type === "light") return by("LIGHT_LEVEL") || by("LIGHT_STATE") || by("Brightness Percent") || null;
  if (type === "relay") return by("STATE") || by("RELAY_STATE") || null;
  let best = null, bestScore = 0;
  for (const v of vars) {
    let sc = 0;
    if (/fan/i.test(v.name)) sc += 3;
    if (/state|status|power|running|on/i.test(v.name)) sc += 2;
    if (/^(on|off|0|1|true|false|running|stopped)$/i.test(String(v.value).trim())) sc += 3;
    if (/menu|icon|url|time|name|version|speed|battery/i.test(v.name)) sc -= 4;
    if (sc > bestScore) { best = v; bestScore = sc; }
  }
  return best;
}
function FanDevices({ data, devices, live, loaded, say, placed, roomName }) {
  const fans = arr(data.settings.fans);
  const [step, setStep] = useState(null);     // null | { list } | { dev, vars, pick, type, off }
  const [q, setQ] = useState("");
  const [busy, setBusy] = useState(false);
  async function save(list, msg) {
    setBusy(true);
    try { const s = await api("/api/fans", { method: "PUT", body: { fans: list } }); loaded(s, true); say(msg); setStep(null); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  async function open() {
    setBusy(true);
    try { const r = await api("/api/project/devices?for=fan"); setStep({ list: arr(r.devices), can: r.can_list }); setQ(""); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  async function choose(dev, keep) {
    setBusy(true);
    try {
      const r = await api(`/api/project/vars?id=${dev.id}`); const vars = arr(r.vars);
      const type = keep ? keep.type : guessFanType({ ...dev, kind: (devices[`${dev.id}:light`] ? "light" : "") });
      const g = guessFanVar(vars, type);
      setStep({ dev, vars, type, pick: keep ? keep.pick : g ? g.name : null, guessed: !!g, off: keep ? keep.off : FAN_TYPES.find(t => t[0] === type)[2] });
    }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const shown = step && step.list ? step.list.filter(d => words.every(w => `${d.name} ${d.room || ""} ${d.driver || ""}`.toLowerCase().includes(w))).slice(0, 200) : [];
  return <div className="card table-card">
    <h2>Extract fans <span className="muted num">{fans.length}</span></h2>
    <p className="muted">A bathroom's extract fan, on a light driver, a fan relay or a fan Experience button. Choose the device and the variable that says whether it's running, then place it in its room on the plan. While it runs, the room can stay occupied longer (someone in the shower), and in Auto mode the driver can turn it off a while after the room empties. Set both on the room's panel.</p>
    {fans.length > 0 && <table>
      <thead><tr><th>Device</th><th>Type</th><th>Variable</th><th>Off command</th><th>Now</th><th>On the plan</th><th /></tr></thead>
      <tbody>{fans.map(x => {
        const d = devices[`${x.id}:fan`] || {}, l = live[x.id] || {}, p = placed.get(`fan:${x.id}`);
        return <tr key={x.id}>
          <td><b>{d.name || x.name || `Device ${x.id}`}</b><br /><small className="muted num">id {x.id}</small></td>
          <td>{(FAN_TYPES.find(t => t[0] === x.type) || [])[1] || x.type}</td>
          <td className="num">{x.var}{d.vars && d.vars.state == null ? <small className="bad-word"> not found on the device</small> : null}</td>
          <td className="num">{x.off}</td>
          <td className="num">{l.seen ? <>{l.on ? <b className="motion-word">Running</b> : "Off"} <small className="muted">reports {l.raw}</small></> : <span className="muted">Not heard</span>}</td>
          <td>{p ? (roomName(p.room) || "Outside any room") : <span className="muted">Not placed</span>}</td>
          <td><button type="button" className="btn small" disabled={busy} onClick={() => save(fans.filter(y => y.id !== x.id), "Extract fan removed. If it's a light driver, it's a light again.")}>Remove</button></td>
        </tr>;
      })}</tbody>
    </table>}
    {!step && <div className="row"><button type="button" className="btn" onClick={open} disabled={busy}>{busy ? "Looking…" : "Add an extract fan"}</button></div>}
    {step && step.list && <div className="stack">
      {!step.can && <div className="banner bad">This controller can't list its devices for the driver (it needs OS 3 or later).</div>}
      <div className="row"><input type="search" placeholder="Search by name, room or driver file" value={q} onChange={e => setQ(e.target.value)} autoFocus style={{ flex: 1 }} />
        <button type="button" className="btn small" onClick={() => setStep(null)}>Cancel</button></div>
      <div className="pick-list"><table><thead><tr><th>Device</th><th>Room</th><th>Driver</th><th /></tr></thead>
        <tbody>{shown.map(d => <tr key={d.id}><td><b>{d.name}</b></td><td>{d.room || <span className="muted">–</span>}</td><td className="num small-note">{d.driver || ""}</td>
          <td><button type="button" className="btn small" disabled={busy} onClick={() => choose(d)}>Choose</button></td></tr>)}</tbody></table>
        {!shown.length && <p className="muted">No devices match.</p>}</div>
    </div>}
    {step && step.dev && <div className="stack">
      <p><b>{step.dev.name}</b> <span className="muted">{step.dev.driver}</span></p>
      <div className="row">
        <Field label="Type"><select value={step.type} onChange={e => { const t = e.target.value; const g = guessFanVar(step.vars, t); setStep(s => ({ ...s, type: t, off: FAN_TYPES.find(x => x[0] === t)[2], pick: g ? g.name : s.pick })); }}>
          {FAN_TYPES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></Field>
        <Field label="Off command" hint="Sent to the device to turn the fan off (only while it's running, so a toggle such as SELECT works too). A light driver takes OFF; a relay, OPEN.">
          <input type="text" value={step.off} maxLength={40} onChange={e => setStep(s => ({ ...s, off: e.target.value.replace(/[^\w-]/g, "") }))} /></Field>
      </div>
      <p className="muted">{step.vars.length ? (step.guessed ? "The variable that looks right is picked. Turn the fan on and off, press Read again, and check its value changes." : "Pick the variable that changes when the fan turns on and off.") : ""}</p>
      {step.vars.length ? <table><thead><tr><th /><th>Variable</th><th>Now</th></tr></thead>
        <tbody>{step.vars.map(v => <tr key={v.id} onClick={() => setStep(s => ({ ...s, pick: v.name }))} style={{ cursor: "pointer" }}>
          <td><input type="radio" name="fanvar" checked={step.pick === v.name} onChange={() => setStep(s => ({ ...s, pick: v.name }))} /></td>
          <td className="num">{v.name} <small className="muted">id {v.id}</small></td><td className="num">{v.value}</td></tr>)}</tbody></table>
        : <div className="banner bad">This device shares no variables with other drivers, so whether the fan runs can't be watched.</div>}
      <div className="row">
        <button type="button" className="btn primary" disabled={busy || !step.pick || !step.off} onClick={() => save([...fans.filter(y => y.id !== step.dev.id), { id: step.dev.id, var: step.pick, type: step.type, off: step.off, name: step.dev.name }], `${step.dev.name} added. Place it in its room on the plan, then set its dwell time and run-on on the room's panel.`)}>Add</button>
        <button type="button" className="btn" disabled={busy} onClick={() => choose(step.dev, step)}>Read again</button>
        <button type="button" className="btn" onClick={open} disabled={busy}>Back</button>
        <button type="button" className="btn" onClick={() => setStep(null)}>Cancel</button>
      </div>
      <small className="muted">Running counts as: a number over 0 (a light's level, a relay's 1), or on, true, closed, active or running. If it shows the wrong way round, tick Reports running the other way round on its panel on the plan.</small>
    </div>}
  </div>;
}

// Advanced Lighting scenes: found, heard or typed in; each given a room, tested, and saved with the floorplan
const sceneKey = x => `s${x.agent}_${x.id}`;
function ScenesSection({ fp, edit, live, say, setSheet }) {
  const [info, setInfo] = useState(null);
  const [found, setFound] = useState(null);
  const [busy, setBusy] = useState(false);
  const [agentText, setAgentText] = useState("");
  const load = () => api("/api/scenes").then(setInfo).catch(e => say(e.message, true));
  useEffect(() => { load(); }, []);
  const listening = info && info.listening;
  useEffect(() => { if (!listening) return; const t = setInterval(load, 2500); return () => clearInterval(t); }, [!!listening]);
  const agents = arr(info && info.agents);
  const agent = Number(agentText) || (agents[0] && agents[0].id) || 0;
  const roomsSorted = [...fp.rooms].sort((a, b) => a.name.localeCompare(b.name));
  const has = (ag, id) => fp.scenes.some(x => x.agent === ag && x.id === id);
  const add = list => {
    const fresh = list.filter(x => !has(x.agent, x.id));
    if (!fresh.length) { say("Those scenes are on the list already."); return; }
    edit(p => { for (const x of fresh) p.scenes.push({ agent: x.agent, id: x.id, name: x.name || `Scene ${x.id}`, room: x.room || null, shared: [] }); });
    say(`Added ${fresh.length} scene${fresh.length === 1 ? "" : "s"}. Give each a room, then Save.`);
  };
  async function discover() {
    setBusy(true);
    try { const r = await api("/api/scenes/discover", { method: "POST" }); setFound(r); await load(); if (!arr(r.found).length) say("The agent didn't give a list of its scenes. Use Listen for scenes, or import a list.", true); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  async function listen(on) {
    try { await api("/api/scenes/listen", { method: "POST", body: { on, agent: Number(agentText) || undefined } }); await load(); if (on) say("Listening: run each scene from a keypad, a touchscreen or the app."); }
    catch (e) { say(e.message, true); }
  }
  async function run(x, action) {
    try { await api("/api/scenes/run", { method: "POST", body: { agent: x.agent, id: x.id, action } }); } catch (e) { say(e.message, true); }
  }
  function importList() {
    let text = "";
    const byName = n => fp.rooms.find(r => r.name.toLowerCase() === String(n || "").trim().toLowerCase());
    setSheet({ kind: "restore", node: <>
      <h3>Import scenes</h3>
      <p className="muted">One scene a line: its ID, its name and (if you like) its room, separated by commas. For example <code>7, Kitchen Bright, Kitchen</code>. They go to the agent {agent || "(none found: type its device id first)"}.</p>
      <textarea rows={8} style={{ width: "100%", fontFamily: "monospace" }} placeholder={"7, Kitchen Bright, Kitchen\n8, Kitchen Off, Kitchen"} onChange={e => { text = e.target.value; }} />
      <div className="row" style={{ marginTop: 10 }}><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button>
        <button className="btn primary" type="button" onClick={() => {
          if (!agent) { say("Type the Advanced Lighting agent's device id first.", true); return; }
          const list = [];
          for (const line of text.split(/\r?\n/)) {
            const [id, name, room] = line.split(/[,;\t]/).map(v => v && v.trim());
            if (!id || !/^\d+$/.test(id)) continue;
            const r = byName(room);
            list.push({ agent, id: Number(id), name: name || `Scene ${id}`, room: r ? r.id : null });
          }
          setSheet(null);
          if (!list.length) { say("No lines with a scene ID were found.", true); return; }
          add(list);
        }}>Import</button></div></> });
  }
  const state = x => { const l = live[sceneKey(x)]; return l ? (l.on ? "Active" : "Off") : "–"; };
  const heard = arr(listening && listening.heard);
  return <div className="pad stack">
    <Head title="Scenes">Advanced Lighting scenes the driver can learn from and, later, run in a room instead of single lights. Changes to this list save with the floorplan (Save at the top).</Head>
    <div className="card">
      <h2>Advanced Lighting agent</h2>
      {agents.length ? <p className="muted">{agents.map(a => `${a.name} (device ${a.id})`).join(", ")}</p>
        : <p className="muted">No Advanced Lighting agent was found in the project. If it's there, type its device id:</p>}
      {!agents.length && <label className="f" style={{ maxWidth: 240 }}><span>Agent device id</span><input type="number" value={agentText} onChange={e => setAgentText(e.target.value)} /></label>}
      <div className="row" style={{ marginTop: 10 }}>
        <button type="button" className="btn" onClick={discover} disabled={busy}>{busy ? "Looking…" : "Look for scenes"}</button>
        {listening ? <button type="button" className="btn primary" onClick={() => listen(false)}>Stop listening</button>
          : <button type="button" className="btn" onClick={() => listen(true)}>Listen for scenes…</button>}
        <button type="button" className="btn" onClick={importList}>Import a list…</button>
        <button type="button" className="btn" disabled={!agent} onClick={() => { const n = Math.max(0, ...fp.scenes.filter(x => x.agent === agent).map(x => x.id)) + 1; add([{ agent, id: n, name: `Scene ${n}` }]); }}>Add a scene</button>
      </div>
      <p className="hint" style={{ marginTop: 8 }}><b>Listen for scenes</b> is the surest way to get each scene's ID: while it listens (10 minutes), run each scene from a keypad, a touchscreen or the app and it appears below.</p>
    </div>
    {listening && <div className="card"><h2>Heard <span className="muted num">· listening until {hm(listening.until_t)}</span></h2>
      {heard.length ? <ul className="checklist">{heard.map(x => <li key={x.agent + ":" + x.id}><span>Scene <b className="num">{x.id}</b> {x.kind === "deactivated" ? "went off" : "ran"} at {new Date(x.t * 1000).toLocaleTimeString()}</span>
        {x.known || has(x.agent, x.id) ? <span className="chip ok">on the list</span> : <button type="button" className="btn small" onClick={() => add([{ agent: x.agent, id: x.id, name: `Scene ${x.id}` }])}>Add</button>}</li>)}</ul>
        : <p className="muted">Nothing yet. Run a scene now.</p>}</div>}
    {found && arr(found.found).length > 0 && <div className="card"><h2>Found {arr(found.found).length} scenes</h2>
      <ul className="checklist">{arr(found.found).map(x => <li key={x.agent + ":" + x.id}><span><b>{x.name}</b> <span className="muted num">ID {x.id}</span></span>
        {has(x.agent, x.id) ? <span className="chip ok">on the list</span> : <button type="button" className="btn small" onClick={() => add([x])}>Add</button>}</li>)}</ul>
      <div className="row" style={{ marginTop: 8 }}><button type="button" className="btn small" onClick={() => add(arr(found.found))}>Add all</button></div></div>}
    <div className="card table-card"><h2>Scenes <span className="muted num">{fp.scenes.length}</span></h2>
      {fp.scenes.length === 0 ? <p className="muted">No scenes yet.</p> : <table>
        <thead><tr><th>Name</th><th>Scene ID</th><th>Room</th><th>Now</th><th>Test</th><th /></tr></thead>
        <tbody>{fp.scenes.map((x, i) => {
          const set = fn => edit(p => fn(p.scenes[i]));
          return <tr key={sceneKey(x)}>
            <td><input type="text" value={x.name} maxLength={40} onChange={e => set(y => { y.name = e.target.value; })} aria-label="Scene name" /></td>
            <td className="num">{x.id}{agents.length > 1 ? <small className="muted"> · agent {x.agent}</small> : null}</td>
            <td><select value={x.room || ""} onChange={e => set(y => { y.room = e.target.value || null; })} className={x.room ? "" : "bad"} aria-label="Room">
              <option value="">Choose a room…</option>{roomsSorted.map(r => <option key={r.id} value={r.id}>{r.name}</option>)}</select></td>
            <td>{state(x) === "Active" ? <b className="motion-word">Active</b> : <span className="muted">{state(x)}</span>}</td>
            <td><div className="row tight"><button type="button" className="btn small" onClick={() => run(x, "activate")}>Activate</button>
              <button type="button" className="btn small" onClick={() => run(x, "deactivate")}>Off</button></div></td>
            <td><button type="button" className="btn small danger" onClick={() => edit(p => { p.scenes.splice(i, 1); })} aria-label={`Remove ${x.name}`}>Remove</button></td>
          </tr>;
        })}</tbody></table>}
      <p className="muted small-note">Activate runs the scene now through the Advanced Lighting agent (ACTIVATE_SCENE); Off runs its toggle scene (DEACTIVATE_SCENE). "Now" follows the agent's events.</p>
    </div>
    {found && arr(found.tried).length > 0 && <details className="more"><summary>What the agent answered</summary><div className="more-body">
      <p>Asking the agent for its scene list isn't documented by Control4, so the driver tried these. If a reply lists scenes but none were found, send it to the driver developer.</p>
      {arr(found.tried).map((x, i) => <p key={i}><code>{x.request}</code>: <code>{x.reply == null ? "no reply" : x.reply || "(empty)"}</code></p>)}</div></details>}
  </div>;
}

function ChecksSection({ checks, dirty, fp, setSection, setSel, setFloorId, data }) {
  if (!checks) return null;
  const go = x => {
    if (x.room) { const r = fp.rooms.find(y => y.id === x.room); if (r) { setFloorId(r.floor); setSel({ kind: "room", id: r.id }); setSection("plan"); } }
    else if (x.device) { const d = fp.devices.find(y => y.id === x.device); if (d) { setFloorId(d.floor); setSel({ kind: "device", id: devKey(d) }); setSection("plan"); } }
  };
  const c = checks.counts || {};
  return <div className="pad stack">
    <Head title="Checks">What has to be right before the driver can start recording. Checked on the plan as last saved{dirty ? " (you have unsaved changes)" : ""}, and again whenever a sensor reports.</Head>
    <div className={"card verdict " + (checks.ready ? "ok" : "bad")}><b>{checks.summary}</b>
      <span className="muted num">{c.floors} floor{c.floors === 1 ? "" : "s"} · {c.rooms} rooms · {c.openings} openings · {c.lights} lights · {c.sensors} sensors placed</span></div>
    {arr(checks.blocks).length > 0 && <div className="card"><h2>To fix</h2><ul className="checklist">{arr(checks.blocks).map((b, i) => <li key={i} className="bad"><span>{b.text}</span>{(b.room || b.device) && <button type="button" className="btn small" onClick={() => go(b)}>Show</button>}</li>)}</ul></div>}
    {arr(checks.warnings).length > 0 && <div className="card"><h2>Worth a look</h2><ul className="checklist">{arr(checks.warnings).map((b, i) => <li key={i} className="warn"><span>{b.text}</span>{(b.room || b.device) && <button type="button" className="btn small" onClick={() => go(b)}>Show</button>}</li>)}</ul></div>}
    {checks.ready && <div className="card"><h2>Next</h2><p className="muted">{data.mode === "Record" ? "Recording. See what the driver is learning on the Insights tab." : "Start recording from the Insights tab (Overview, Mode: Record), or with the Mode property in Composer."}</p></div>}
  </div>;
}

function SettingsSection({ data, setData, say }) {
  const s = data.settings;
  async function put(patch) {
    try { const r = await api("/api/settings", { method: "PUT", body: patch }); setData(d => ({ ...d, settings: r })); say("Saved."); } catch (e) { say(e.message, true); }
  }
  return <div className="pad stack">
    <Head title="Settings">These save straight away. The floorplan saves with the Save button.</Head>
    <div className="card form-grid">
      <Field label="Snap to the grid" hint="Corners, lights and sensors line up with the grid while you draw.">
        <select value={s.setup.snap !== false ? "on" : "off"} onChange={e => put({ setup: { snap: e.target.value === "on" } })}><option value="on">On</option><option value="off">Off</option></select></Field>
      <Field label="Sensor pulse when clear" hint="A slow, faint blue pulse in each motion sensor's area while it sees no one. Off shows a still area; motion still pulses orange.">
        <select value={s.setup.idle_pulse !== false ? "on" : "off"} onChange={e => put({ setup: { idle_pulse: e.target.value === "on" } })}><option value="on">On</option><option value="off">Off</option></select></Field>
      <Field label="Debug level" hint="Also the Debug Level property in Composer. Info or Debug writes more to the Lua log.">
        <select value={s.debug} onChange={e => put({ debug: e.target.value })}>{["Error", "Info", "Debug"].map(x => <option key={x}>{x}</option>)}</select></Field>
    </div>
    <div className="card"><h2>Learning</h2><p className="muted">The mode, the times of day, how learning fades and the Auto mode settings are on the Insights tab. Each room's own Auto settings are on its panel on the Floorplan.</p></div>
  </div>;
}

// put text on the clipboard: the Clipboard API, else the older copy command; false when neither works
async function copyText(text) {
  try { if (navigator.clipboard && navigator.clipboard.writeText) { await navigator.clipboard.writeText(text); return true; } } catch (e) {}
  try {
    const ta = document.createElement("textarea");
    ta.value = text; ta.setAttribute("readonly", ""); ta.style.position = "fixed"; ta.style.opacity = "0";
    document.body.appendChild(ta); ta.select();
    const ok = document.execCommand && document.execCommand("copy");
    ta.remove();
    return !!ok;
  } catch (e) { return false; }
}

function BackupSection({ data, loaded, say, setSheet, revert, dirty }) {
  const file = useRef(null);
  const [busy, setBusy] = useState(false);
  async function take() {
    setBusy(true);
    try { const b = await api("/api/backup"); const d = new Date(); download(`intelligent-occupancy-${d.toISOString().slice(0, 10)}.json`, JSON.stringify(b)); say("Backup downloaded."); }
    catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  // the backup as text on the clipboard, for when Composer's tab won't download a file: paste it into a text file
  // (or a message). Without the floor pictures it is much smaller.
  const [pictures, setPictures] = useState(false);
  async function copy() {
    setBusy(true);
    let text;
    try {
      const b = await api("/api/backup");
      if (!pictures) { b.images = {}; b.pictures_left_out = true; }
      text = JSON.stringify(b);
    } catch (e) { say(e.message, true); setBusy(false); return; }
    setBusy(false);
    const size = text.length > 1e6 ? `${(text.length / 1e6).toFixed(1)} MB` : `${Math.max(1, Math.round(text.length / 1000))} KB`;
    if (await copyText(text)) { say(`Backup copied to the clipboard (${size}). Paste it into a text file, or into a message.`); return; }
    // the clipboard refused: show it to copy by hand
    setSheet({ kind: "copy", node: <>
      <h3>Copy the backup</h3>
      <p className="muted">This browser didn't let the page use the clipboard. Click in the box, press Ctrl+A, then Ctrl+C ({size}).</p>
      <textarea readOnly value={text} rows={10} style={{ width: "100%", fontFamily: "monospace", fontSize: 11 }} onFocus={e => e.target.select()} autoFocus />
      <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Close</button></div></> });
  }
  function pick(e) {
    const f = e.target.files && e.target.files[0];
    e.target.value = "";
    if (!f) return;
    const r = new FileReader();
    r.onload = () => {
      let b;
      try { b = JSON.parse(r.result); } catch (x) { say("That file isn't a backup.", true); return; }
      if (!b || b.kind !== "intelligent-occupancy-backup") { say("That file isn't an Intelligent Occupancy backup.", true); return; }
      const rooms = arr(b.floorplan && b.floorplan.rooms).length;
      setSheet({ kind: "restore", node: <>
        <h3>Restore this backup?</h3>
        <p className="muted">From {b.saved_at ? new Date(b.saved_at * 1000).toLocaleString() : "an unknown date"} (driver {b.version}): {rooms} rooms, {arr(b.floorplan && b.floorplan.devices).length} placed devices. It replaces the floorplan, its pictures and the settings{dirty ? ", and your unsaved changes" : ""}.</p>
        <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button>
          <button className="btn danger" type="button" onClick={async () => {
            setSheet(null); setBusy(true);
            try { const s = await api("/api/backup", { method: "PUT", body: b }); loaded(s); say("Backup restored."); } catch (x) { say(x.message, true); } finally { setBusy(false); }
          }}>Restore</button></div></> });
    };
    r.readAsText(f);
  }
  return <div className="pad stack">
    <Head title="Backup">A backup holds the floorplan, its background pictures, the settings, what was learned and the event log. Keep one after any big change.</Head>
    <div className="card"><h2>Back up and restore</h2>
      <div className="row"><button type="button" className="btn primary" onClick={take} disabled={busy}>Download a backup</button>
        <button type="button" className="btn" onClick={() => file.current.click()} disabled={busy}>Restore from a file…</button>
        <input ref={file} type="file" accept="application/json,.json" hidden onChange={pick} /></div>
      <div className="row" style={{ marginTop: 10 }}>
        <button type="button" className="btn" onClick={copy} disabled={busy}>Copy backup to the clipboard</button>
        <Check label="With the floor pictures" checked={pictures} onChange={setPictures} />
      </div>
      <p className="muted small-note">For when Download a backup saves nothing (some Composer versions block downloads from a tab). Paste it into a text file saved as .json to keep it, or into a message to send it. It holds the floorplan, the settings, what was learned and the event log; Restore from a file takes it back.</p></div>
    <div className="card"><h2>Undo the last save</h2>
      <p className="muted">The driver keeps the floorplan as it was before the last save.</p>
      <button type="button" className="btn" disabled={!data.saved.has_prev || busy} onClick={revert}>Go back to the earlier save</button></div>
  </div>;
}

createRoot(document.getElementById("root")).render(<App />);
