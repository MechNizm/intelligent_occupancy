// Intelligent Occupancy: Control. Opened by the companion button (Intelligent Occupancy Control) on touchscreens and
// in the app, through the Navigator bridge: automatic control on and off for the whole home and for each room.
// ?room=<id> shows one room (and the whole home). The Touchscreen Control and Touchscreen PIN properties of the
// main driver decide whether changes may be made here.
import React, { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { api, applyTheme, applyDriverTheme, params, pageOutOfDate } from "../shared/api.js";
import "../shared/ui.css";
import "../setup/setup.css";
import "./control.css";
import "../shared/glass.css";
import { Diagnostics } from "../shared/Diagnostics.jsx";
import { ThemeToggle } from "../shared/ThemeToggle.jsx";

applyTheme();
const arr = x => (Array.isArray(x) ? x : []);
const ONE = params.get("room") || "";
const hm = t => { const d = new Date(t * 1000); return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`; };
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
function when(t, now) {
  const a = new Date(t * 1000), b = new Date(now * 1000);
  const days = Math.round((new Date(a.getFullYear(), a.getMonth(), a.getDate()) - new Date(b.getFullYear(), b.getMonth(), b.getDate())) / 86400000);
  return `${days === 0 ? "today" : days === 1 ? "tomorrow" : DAYS[a.getDay()]} ${hm(t)}`;
}

function App() {
  const [d, setD] = useState(null);
  const [err, setErr] = useState(null);
  const [busy, setBusy] = useState(null);
  const [notice, setNotice] = useState(null);
  const [pinFor, setPinFor] = useState(null);    // the change waiting for a PIN
  const pin = useRef("");
  const key = useRef(null);
  const say = (text, bad) => { setNotice({ text, bad }); clearTimeout(say.t); say.t = setTimeout(() => setNotice(null), bad ? 6000 : 2500); };

  const load = async () => {
    const c = await api("/api/control" + (key.current != null ? `?key=${key.current}` : ""));
    if (c.same) return;
    if (pageOutOfDate(c.version)) return;
    key.current = c.key;
    applyDriverTheme({ theme: c.theme });
    setD(c);
  };
  useEffect(() => { load().catch(setErr); }, []);
  useEffect(() => {
    // every 4 s while showing; slower (up to 10x) while the driver doesn't answer (CLAUDE.md 6)
    let t, wait = 4000, live = true;
    const tick = async () => {
      if (!document.hidden && !busy) { try { await load(); wait = 4000; } catch (e) { wait = Math.min(40000, wait * 2); } }
      if (live) t = setTimeout(tick, wait);
    };
    t = setTimeout(tick, wait);
    return () => { live = false; clearTimeout(t); };
  }, [busy]);

  async function change(body, label) {
    setBusy(label);
    try {
      const c = await api("/api/control", { method: "PUT", body: pin.current ? { ...body, pin: pin.current } : body });
      key.current = null; setD(c); setPinFor(null);
    } catch (e) {
      if (e.body && e.body.pin) { if (pin.current) say("Wrong PIN", true); pin.current = ""; setPinFor({ body, label }); }
      else say(e.message, true);
    } finally { setBusy(null); }
  }

  if (err) return <div className="std page-error"><h1>Automatic control</h1><p className="err">{String(err.message || err)}</p><Diagnostics error={err} /></div>;
  if (!d) return null;
  const rooms = ONE ? arr(d.rooms).filter(r => r.id === ONE) : arr(d.rooms);
  const off = arr(d.rooms).filter(r => !r.own).length;
  const next = arr(d.next)[0];
  const nextEntry = next && arr(d.schedule).find(e => e.id === next.id);
  const nextText = nextEntry && `${nextEntry.action === "enable" ? "On" : "Off"} ${nextEntry.target === "home" ? "for the whole home" : "in " + arr(nextEntry.rooms).map(id => (arr(d.rooms).find(r => r.id === id) || {}).name).filter(Boolean).join(", ")} ${when(next.t, d.now)}`;
  const locked = !d.touch.allowed;
  const byFloor = arr(d.floors).map(f => ({ ...f, rooms: rooms.filter(r => r.floor === f.id) })).filter(f => f.rooms.length);

  return <div className={"std ctl" + (ONE ? " one" : "")}>
    <header className="top">
      <div className="brand"><Mark /><b>Automatic control</b></div>
      <div className="row">
        {nextText && <span className="pill" title="The next schedule entry">Next: {nextText}</span>}
        {locked && <span className="pill warn">View only</span>}
        <ThemeToggle />
      </div>
    </header>
    <main className="ctl-body">
      <section className={"home-card" + (d.enabled ? " on" : " off")}>
        <div>
          <h2>Whole home</h2>
          <p className="muted">{d.enabled ? (off ? `On; off in ${off} room${off === 1 ? "" : "s"}` : "On in every room") : "Off: no room is controlled"}</p>
        </div>
        <Switch on={d.enabled} big disabled={locked || !!busy} label="Whole home" onClick={() => change({ enabled: !d.enabled }, "home")} />
      </section>
      {rooms.length === 0 && <p className="muted pad">{ONE ? "That room isn't on the floorplan any more. Choose another in the button's Show property." : "No rooms yet. Draw the floorplan on the Setup tab in Composer."}</p>}
      {byFloor.map(f => <section key={f.id} className="floor-group">
        {!ONE && arr(d.floors).length > 1 && <h3>{f.name}</h3>}
        <div className={"room-grid" + (ONE ? " single" : "")}>
          {f.rooms.map(r => <div key={r.id} className={"room-card" + (r.on ? " on" : r.why === "home" ? " held" : " off")}>
            <div className="rc-text"><b>{r.name}</b><small>{r.on ? "Active" : r.why === "home" ? "Held off: whole home is off" : "Disabled"}</small></div>
            <Switch on={r.own} held={r.own && !r.on} disabled={locked || !!busy} label={r.name} onClick={() => change({ room: r.id, on: !r.own }, r.id)} />
          </div>)}
        </div>
      </section>)}
      {locked && <p className="muted small-note pad">Changes from touchscreens are switched off in the driver's Touchscreen Control property.</p>}
    </main>
    {pinFor && <PinPad close={() => setPinFor(null)} go={p => { pin.current = p; change(pinFor.body, pinFor.label); }} />}
    {notice && <div className={"toast" + (notice.bad ? " bad" : "")} role="status">{notice.text}</div>}
  </div>;
}

function Switch({ on, held, big, disabled, label, onClick }) {
  return <button type="button" role="switch" aria-checked={!!on} aria-label={label} disabled={disabled}
    className={"switch" + (on ? " on" : "") + (held ? " held" : "") + (big ? " big" : "")} onClick={onClick}><i /></button>;
}

function PinPad({ close, go }) {
  const [p, setP] = useState("");
  const add = k => setP(x => (x + k).slice(0, 8));
  return <div className="sheet" onPointerDown={e => e.target === e.currentTarget && close()}>
    <div className="box pinpad" role="dialog" aria-modal="true" aria-label="PIN">
      <h3>PIN</h3>
      <div className="pin-dots num" aria-live="polite">{p.replace(/./g, "•") || <span className="muted">Enter the PIN</span>}</div>
      <div className="keys">{["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "OK"].map(k => <button key={k} type="button" className={"btn" + (k === "OK" ? " primary" : "")}
        onClick={() => (k === "⌫" ? setP(x => x.slice(0, -1)) : k === "OK" ? p && go(p) : add(k))}>{k}</button>)}</div>
      <button type="button" className="btn small" onClick={close}>Cancel</button>
    </div>
  </div>;
}

function Mark() {
  return <svg viewBox="0 0 32 32" width="30" height="30" aria-hidden="true"><rect x="2" y="2" width="28" height="28" rx="7" fill="var(--accent)" fillOpacity=".16" stroke="var(--accent)" strokeWidth="1.5" />
    <path d="M7 15l9-7 9 7" fill="none" stroke="var(--accent)" strokeWidth="1.8" strokeLinejoin="round" strokeLinecap="round" /><rect x="9" y="17" width="14" height="7" rx="3.5" fill="var(--ok)" /><circle cx="19.5" cy="20.5" r="2.4" fill="#fff" /></svg>;
}

createRoot(document.getElementById("root")).render(<App />);
