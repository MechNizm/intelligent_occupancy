// Intelligent Occupancy: Feedback (0.5.0). The main driver's Feedback tab in Composer, and the page of the companion
// button Intelligent Occupancy Feedback on touchscreens and in the app (through the Navigator bridge).
// Auto mode's recent actions, newest first: each can be scored (right, too early, too late, wrong room...), with a
// note. The driver adds its own guess where what happened next says how it went. "Report a miss" records something
// Auto mode didn't do. The summary shows the last 7 days and what to try where the same thing keeps coming up.
import React, { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { api, applyTheme, applyDriverTheme, pageOutOfDate, hm } from "../shared/api.js";
import "../shared/ui.css";
import "../setup/setup.css";
import "./feedback.css";
import "../shared/glass.css";
import { Diagnostics } from "../shared/Diagnostics.jsx";
import { ThemeToggle } from "../shared/ThemeToggle.jsx";

applyTheme();
const arr = x => (Array.isArray(x) ? x : []);

const KIND = {
  ahead: { icon: "ahead", title: i => `Lit ${i.room_name} ahead`, sub: i => i.from_name ? `Expected from ${i.from_name}` : "" },
  auto_on: { icon: "on", title: i => `Lights on in ${i.room_name}`, sub: () => "As someone came in" },
  ahead_off: { icon: "off", title: i => `Turned off ${i.room_name}, lit ahead`, sub: i => i.why === "wrong" ? "They went somewhere else" : "Nobody came" },
  warn: { icon: "warn", title: i => `Dimmed ${i.room_name}`, sub: () => "Empty: a warning before turning off" },
  auto_off: { icon: "off", title: i => `Turned off ${i.room_name}`, sub: () => "The room was empty" },
  came_back: { icon: "back", title: i => `Back on in ${i.room_name}`, sub: () => "Someone moved during the warning" },
  hold: { icon: "hold", title: i => `Left ${i.room_name} alone`, sub: () => "A light was changed by hand: on hold" },
  missed: { icon: "miss", title: i => `Reported in ${i.room_name || "the home"}`, sub: () => "Something Auto mode didn't do" },
};

function ago(t, now) {
  const m = Math.round((now - t) / 60);
  if (m < 1) return "just now";
  if (m < 60) return `${m} min ago`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h} h ago`;
  const d = new Date(t * 1000);
  return d.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });
}

function App() {
  const [d, setD] = useState(null);
  const [err, setErr] = useState(null);
  const [busy, setBusy] = useState(null);
  const [filter, setFilter] = useState("todo");
  const [miss, setMiss] = useState(false);
  const [notice, setNotice] = useState(null);
  const key = useRef(null);
  const say = (text, bad) => { setNotice({ text, bad }); clearTimeout(say.t); say.t = setTimeout(() => setNotice(null), bad ? 6000 : 2500); };

  const load = async () => {
    const r = await api("/api/feedback" + (key.current != null ? `?key=${key.current}` : ""));
    if (r.same) return;
    if (pageOutOfDate(r.version)) return;
    key.current = r.key;
    applyDriverTheme({ theme: r.theme });
    setD(r);
  };
  useEffect(() => { load().catch(setErr); }, []);
  useEffect(() => {
    // every 5 s while showing; slower (up to 10x) while the driver doesn't answer (CLAUDE.md 6)
    let t, wait = 5000, live = true;
    const tick = async () => {
      if (!document.hidden && !busy) { try { await load(); wait = 5000; } catch (e) { wait = Math.min(50000, wait * 2); } }
      if (live) t = setTimeout(tick, wait);
    };
    t = setTimeout(tick, wait);
    return () => { live = false; clearTimeout(t); };
  }, [busy]);

  async function send(path, method, body, label) {
    setBusy(label);
    try { const r = await api(path, { method, body }); key.current = r.key; setD(r); return true; }
    catch (e) { say(e.message, true); return false; }
    finally { setBusy(null); }
  }
  const score = (it, s, note) => send("/api/feedback", "PUT", note === undefined ? { id: it.id, score: s } : { id: it.id, score: s, note }, it.id);

  if (err) return <div className="std page-error"><h1>Feedback</h1><p className="err">{String(err.message || err)}</p><Diagnostics error={err} /></div>;
  if (!d) return null;
  const items = arr(d.items);
  const todo = items.filter(i => !i.score && i.kind !== "missed");
  const shown = filter === "todo" ? todo : items;
  const sm = d.summary || {};
  const locked = !(d.touch && d.touch.allowed);
  const label = (kind, id) => (arr(d.scores[kind]).find(s => s.id === id) || {}).label || id;

  return <div className="std fb">
    <header className="top">
      <div className="brand"><Mark /><b>Feedback</b></div>
      <div className="row">
        <span className={"pill" + (d.auto ? " ok" : " warn")}>{d.auto ? (d.paused ? "Auto, paused" : "Auto") : `${d.mode}: listed in Auto mode`}</span>
        {locked && <span className="pill warn">View only</span>}
        <ThemeToggle />
      </div>
    </header>
    <main className="fb-body">
      <section className="fb-list" aria-label="Auto mode's actions">
        <div className="fb-tools">
          <div className="seg" role="group" aria-label="Show">
            <button type="button" aria-pressed={filter === "todo"} onClick={() => setFilter("todo")}>To score ({todo.length})</button>
            <button type="button" aria-pressed={filter === "all"} onClick={() => setFilter("all")}>All ({items.length})</button>
          </div>
          <button type="button" className="btn small" disabled={locked} onClick={() => setMiss(true)}>Report a miss</button>
        </div>
        {d.unreadable && <p className="banner bad">The saved feedback couldn't be read. Its copies are kept until you score something here.</p>}
        {shown.length === 0 && <div className="fb-empty">
          {items.length === 0
            ? <><b>Nothing to score yet</b><span className="muted">{d.auto ? "Actions appear here as Auto mode lights the way, dims empty rooms and turns them off." : "Switch the driver to Auto mode (Insights tab). Its actions appear here as it lights the way and turns empty rooms off."}</span></>
            : <><b>All scored</b><span className="muted">Thank you. New actions appear here as they happen.</span></>}
        </div>}
        {shown.map(it => <Item key={it.id} it={it} now={d.now} scores={arr(d.scores[it.kind])} busy={busy === it.id} locked={locked} score={score} label={label} />)}
      </section>
      <aside className="fb-side">
        <section className="card fb-sum">
          <h2>Last 7 days</h2>
          <div className="fb-big"><span className="num">{sm.right != null ? Math.round(sm.right * 100) + "%" : "–"}</span><small className="muted">right, of the actions scored</small></div>
          <dl className="kv">
            <dt>Actions</dt><dd>{sm.actions || 0}</dd>
            <dt>Scored</dt><dd>{sm.scored || 0}</dd>
            <dt>To score</dt><dd>{sm.unscored || 0}</dd>
          </dl>
          {Object.keys(sm.scores || {}).filter(k => !k.endsWith("/good")).length > 0 && <ul className="fb-counts">
            {Object.entries(sm.scores).filter(([k]) => !k.endsWith("/good")).sort((a, b) => b[1] - a[1]).slice(0, 5).map(([k, n]) => {
              const [kind, s] = k.split("/");
              return <li key={k}><span>{kindName(kind)}: {label(kind, s).toLowerCase()}</span><b className="num">{n}</b></li>;
            })}
          </ul>}
        </section>
        {arr(sm.advice).length > 0 && <section className="card fb-advice">
          <h2>Worth trying</h2>
          <ul>{arr(sm.advice).slice(0, 4).map(a => <li key={a.room + a.key}><b>{a.room_name}</b> <span className="muted">({a.n}×)</span><br />{a.text}</li>)}</ul>
        </section>}
      </aside>
    </main>
    {miss && <MissSheet d={d} close={() => setMiss(false)} send={async b => { if (await send("/api/feedback/missed", "POST", b, "miss")) { setMiss(false); say("Thanks: recorded"); } }} />}
    {notice && <div className={"toast" + (notice.bad ? " bad" : "")} role="status">{notice.text}</div>}
  </div>;
}

const kindName = k => ({ ahead: "Lit ahead", auto_on: "On entering", ahead_off: "Off after lit ahead", warn: "Warning", auto_off: "Off when empty", came_back: "Back on", hold: "On hold", missed: "Missed" }[k] || k);

function Item({ it, now, scores, busy, locked, score, label }) {
  const k = KIND[it.kind] || { icon: "on", title: () => it.kind, sub: () => "" };
  const [noting, setNoting] = useState(false);
  const [note, setNote] = useState(it.note || "");
  useEffect(() => setNote(it.note || ""), [it.note]);
  const lights = arr(it.lights).map(l => l.name + (l.level != null ? ` ${l.level}%` : "")).join(", ");
  const sub = [k.sub(it), it.band].filter(Boolean).join(" · ");
  const hintLabel = it.hint && label(it.kind, it.hint);
  return <article className={"fb-item" + (it.score ? (it.score === "good" ? " good" : " bad") : "")}>
    <div className={"fb-ic " + k.icon} aria-hidden="true"><KindIcon kind={k.icon} /></div>
    <div className="fb-main">
      <div className="fb-head">
        <b>{k.title(it)}</b>
        <span className="muted num" title={new Date(it.t * 1000).toLocaleString()}>{hm(it.t)} · {ago(it.t, now)}</span>
      </div>
      {sub && <div className="muted fb-sub">{sub}</div>}
      {lights && <div className="fb-lights">{lights}</div>}
      {it.hint && !it.score && <div className="fb-hint">
        <span><b>Looks like:</b> {hintLabel}{it.hint_why ? ` (${it.hint_why.toLowerCase()})` : ""}</span>
        <button type="button" className="btn small" disabled={locked || busy} onClick={() => score(it, it.hint)}>Agree</button>
      </div>}
      {it.kind === "missed"
        ? <div className="fb-done"><span className="chip on">{label("missed", it.score)}</span>{it.note && <span className="fb-note">“{it.note}”</span>}</div>
        : <div className="chips" role="group" aria-label={"Score: " + k.title(it)}>
          {scores.map(s => <button key={s.id} type="button" className={"chip" + (s.id === "good" ? " good" : "")} aria-pressed={it.score === s.id}
            disabled={locked || busy} onClick={() => score(it, it.score === s.id ? "" : s.id)}>{s.id === "good" && <Tick />}{s.label}</button>)}
          {!noting && <button type="button" className="chip ghost" disabled={locked || busy} onClick={() => setNoting(true)}>{it.note ? "Edit note" : "Add a note"}</button>}
        </div>}
      {it.note && !noting && it.kind !== "missed" && <div className="fb-note">“{it.note}”</div>}
      {noting && <form className="fb-noteform" onSubmit={e => { e.preventDefault(); score(it, it.score || "", note); setNoting(false); }}>
        <input type="text" maxLength={200} value={note} onChange={e => setNote(e.target.value)} placeholder="What went wrong, or what you expected" aria-label="Note" autoFocus />
        <button type="submit" className="btn small primary" disabled={busy}>Save</button>
        <button type="button" className="btn small" onClick={() => { setNoting(false); setNote(it.note || ""); }}>Cancel</button>
      </form>}
    </div>
  </article>;
}

function MissSheet({ d, close, send }) {
  const [room, setRoom] = useState(arr(d.rooms)[0] ? arr(d.rooms)[0].id : "");
  const [what, setWhat] = useState("no_on");
  const [note, setNote] = useState("");
  return <div className="sheet" onPointerDown={e => e.target === e.currentTarget && close()}>
    <form className="box fb-miss" role="dialog" aria-modal="true" aria-label="Report a miss" onSubmit={e => { e.preventDefault(); send({ room, what, note }); }}>
      <h3>Report a miss</h3>
      <p className="muted">Something Auto mode should have done, recorded as now.</p>
      <label className="f"><span>Room</span>
        <select value={room} onChange={e => setRoom(e.target.value)}>
          <option value="">The whole home</option>
          {arr(d.rooms).map(r => <option key={r.id} value={r.id}>{r.name}</option>)}
        </select></label>
      <div className="chips" role="group" aria-label="What happened">
        {arr(d.scores.missed).map(s => <button key={s.id} type="button" className="chip" aria-pressed={what === s.id} onClick={() => setWhat(s.id)}>{s.label}</button>)}
      </div>
      <label className="f"><span>Note (optional)</span><input type="text" maxLength={200} value={note} onChange={e => setNote(e.target.value)} placeholder="For example: came home at 18:30 and the hall stayed dark" /></label>
      <div className="row end"><button type="button" className="btn" onClick={close}>Cancel</button><button type="submit" className="btn primary">Send</button></div>
    </form>
  </div>;
}

function Tick() { return <svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><path d="M3 8.5l3 3 7-7" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" /></svg>; }

function KindIcon({ kind }) {
  const st = { fill: "none", stroke: "currentColor", strokeWidth: 1.8, strokeLinecap: "round", strokeLinejoin: "round" };
  if (kind === "ahead") return <svg viewBox="0 0 24 24" width="20" height="20"><path d="M4 12h11M11 7l5 5-5 5" {...st} /><circle cx="20" cy="12" r="2" fill="currentColor" /></svg>;
  if (kind === "on") return <svg viewBox="0 0 24 24" width="20" height="20"><path d="M9 18h6M10 21h4M12 3a6 6 0 00-4 10.5c.7.7 1 1.5 1 2.5h6c0-1 .3-1.8 1-2.5A6 6 0 0012 3z" {...st} /></svg>;
  if (kind === "off") return <svg viewBox="0 0 24 24" width="20" height="20"><path d="M12 4v7M7.5 6.8a7 7 0 109 0" {...st} /></svg>;
  if (kind === "warn") return <svg viewBox="0 0 24 24" width="20" height="20"><circle cx="12" cy="12" r="8" {...st} /><path d="M12 4a8 8 0 010 16z" fill="currentColor" /></svg>;
  if (kind === "back") return <svg viewBox="0 0 24 24" width="20" height="20"><path d="M9 7L4 12l5 5M4 12h11a5 5 0 010 10" {...st} /></svg>;
  if (kind === "hold") return <svg viewBox="0 0 24 24" width="20" height="20"><path d="M8 11V6a2 2 0 014 0v5M12 10V5a2 2 0 014 0v7M8 11a2 2 0 00-4 0v2a8 8 0 0016 0V9a2 2 0 00-4 0" {...st} /></svg>;
  return <svg viewBox="0 0 24 24" width="20" height="20"><circle cx="12" cy="12" r="8" {...st} /><path d="M12 8v5M12 16v.5" {...st} /></svg>;
}

function Mark() {
  return <svg viewBox="0 0 32 32" width="30" height="30" aria-hidden="true"><rect x="2" y="2" width="28" height="28" rx="7" fill="var(--accent)" fillOpacity=".16" stroke="var(--accent)" strokeWidth="1.5" />
    <rect x="7" y="8" width="18" height="12" rx="4" fill="none" stroke="var(--accent)" strokeWidth="1.8" /><path d="M10 20l-1.5 4 5-4" fill="var(--accent)" />
    <path d="M16 10.6l1.2 2.4 2.6.4-1.9 1.8.5 2.6-2.4-1.3-2.4 1.3.5-2.6-1.9-1.8 2.6-.4z" fill="var(--lamp)" /></svg>;
}

createRoot(document.getElementById("root")).render(<App />);
