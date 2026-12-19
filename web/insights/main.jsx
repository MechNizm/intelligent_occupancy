// Intelligent Occupancy: Insights (Composer tab). What the driver has learned, the mode, and the learning settings.
// Spec: "Pages" (Insights), "Record mode", "Learning model".
import React, { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { api, applyTheme, applyDriverTheme, pageOutOfDate } from "../shared/api.js";
import "../shared/ui.css";
import "../setup/setup.css";
import "./insights.css";
import "../shared/glass.css";
import { Diagnostics } from "../shared/Diagnostics.jsx";
import { ThemeToggle } from "../shared/ThemeToggle.jsx";

applyTheme();
const arr = x => (Array.isArray(x) ? x : []);
const pct = v => `${Math.round((v || 0) * 100)}%`;
const n1 = v => (v >= 10 ? Math.round(v) : Math.round(v * 10) / 10);
const dur = s => (s < 90 ? `${Math.round(s)} s` : s < 5400 ? `${Math.round(s / 60)} min` : `${Math.round(s / 360) / 10} h`);
const hm = t => { const d = new Date(t * 1000); return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}:${String(d.getSeconds()).padStart(2, "0")}`; };
const day = t => (t ? new Date(t * 1000).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" }) : "–");
const SECTIONS = [["overview", "Overview"], ["shadow", "Shadow report"], ["rooms", "Rooms"], ["routes", "Routes"], ["devices", "Devices"], ["log", "Event log"], ["settings", "Learning settings"]];
const WHO = { person: "A person", scene: "A scene or programming", quiet: "No one about (timer or the app)", driver: "This driver", programmed: "Programming (marked on the light)" };

function App() {
  const [d, setD] = useState(null);
  const [err, setErr] = useState(null);
  const [section, setSection] = useState("overview");
  const [band, setBand] = useState(null);
  const [notice, setNotice] = useState(null);
  const [sheet, setSheet] = useState(null);
  const say = (text, bad) => { setNotice({ text, bad }); clearTimeout(say.t); say.t = setTimeout(() => setNotice(null), bad ? 7000 : 3500); };
  const load = async () => {
    const [s, ins] = await Promise.all([api("/api/prefs"), api("/api/insights")]);
    applyDriverTheme(s);
    setD(ins);
    setBand(b => b || nowBand(ins));
    return ins;
  };
  useEffect(() => { load().catch(setErr); }, []);
  useEffect(() => {   // every 10 s while the page is showing (faster while relearning)
    let t;
    const tick = async () => { if (!document.hidden) { try { await load(); } catch (e) {} } t = setTimeout(tick, d && d.relearn ? 1500 : 10000); };
    t = setTimeout(tick, 10000);
    return () => clearTimeout(t);
  }, [!!(d && d.relearn)]);
  if (err) return <div className="std page-error"><h1>Insights</h1><p className="err">{String(err.message || err)}</p><Diagnostics error={err} /></div>;
  if (!d) return null;
  const names = {};
  for (const r of arr(d.rooms)) names[r.id] = r.name;
  const ctx = { d, setD, band, setBand, names, say, setSheet, setSection, load };
  return <div className="std app">
    <aside className="nav">
      <div className="brand"><Mark /><div><b>Intelligent Occupancy</b><small>Insights</small></div></div>
      <nav>{SECTIONS.map(([id, label]) => <button key={id} type="button" aria-current={section === id ? "page" : undefined} onClick={() => setSection(id)}>{label}</button>)}</nav>
      <div className="nav-foot"><ThemeToggle /></div>
    </aside>
    <main>
      <header className="top">
        <div className="pills">
          <span className={"pill " + (d.mode !== "Setup" ? "ok" : "")}>{d.mode === "Record" ? "Recording" : d.mode === "Shadow" ? "Shadow: learning and scoring" : "Setup: not recording"}</span>
          {d.shadow && d.shadow.totals && d.shadow.totals.score != null && <span className="pill">Predictions {pct(d.shadow.totals.score)} right</span>}
          <span className="pill">Learned {pct(d.progress.home)}</span>
          {d.relearn && <span className="pill warn">Relearning: day {d.relearn.i} of {d.relearn.n}</span>}
        </div>
      </header>
      {d.model.unreadable && <div className="banner bad">The saved learning couldn't be read. Learning goes on into a new copy, and the old one is kept until you relearn from history or forget everything.</div>}
      <div className="pad stack">
        {section === "overview" && <Overview {...ctx} />}
        {section === "shadow" && <Shadow {...ctx} />}
        {section === "rooms" && <Rooms {...ctx} />}
        {section === "routes" && <Routes {...ctx} />}
        {section === "devices" && <Devices {...ctx} />}
        {section === "log" && <Log {...ctx} />}
        {section === "settings" && <LearnSettings {...ctx} />}
      </div>
    </main>
    {notice && <div className={"toast" + (notice.bad ? " bad" : "")} role="status">{notice.text}</div>}
    {sheet && <div className="sheet" onPointerDown={e => e.target === e.currentTarget && setSheet(null)}><div className="box" role="dialog" aria-modal="true">{sheet}</div></div>}
  </div>;
}

function nowBand(ins) {
  // the band key for this moment, from the driver's band edges: weekday or weekend, then the last band started
  const dt = new Date(), we = dt.getDay() === 0 || dt.getDay() === 6, h = dt.getHours();
  let id = null;
  for (const e of arr(ins.settings && ins.settings.bands)) if (h >= e.from) id = e.id;
  return id ? `${we ? "we" : "wd"}:${id}` : (arr(ins.bands)[0] || {}).key;
}

function Mark() {
  return <svg viewBox="0 0 32 32" width="30" height="30" aria-hidden="true"><rect x="2" y="2" width="28" height="28" rx="7" fill="var(--accent)" fillOpacity=".16" stroke="var(--accent)" strokeWidth="1.5" />
    <path d="M9 23V13l7-5 7 5v10" fill="none" stroke="var(--accent)" strokeWidth="1.8" strokeLinejoin="round" /><circle cx="16" cy="17" r="2.6" fill="var(--lamp)" /></svg>;
}
function Head({ title, children }) { return <div className="page-head"><h1>{title}</h1>{children && <p>{children}</p>}</div>; }
// "Monday to Friday, 12:00 to 17:00" for a band
function bandHours(b) {
  if (!b || b.from == null || b.to == null) return "";
  const hh = h => String(h % 24).padStart(2, "0") + ":00";
  const days = String(b.key).startsWith("we:") ? "Saturday and Sunday" : "Monday to Friday";
  return `${days}, ${hh(b.from)} to ${hh(b.to)}${b.to >= 24 ? " (midnight)" : ""}`;
}
function BandPicker({ d, band, setBand }) {
  const list = arr(d.bands);
  const cur = list.find(b => b.key === band);
  // the previous or next time of day, round from the last to the first (0.6.18)
  const step = n => { if (!list.length) return; const i = list.findIndex(b => b.key === band); setBand(list[((i < 0 ? 0 : i) + n + list.length) % list.length].key); };
  return <div className="band-row"><label className="f band-pick"><span>Time of day</span>
    <div className="band-step">
      <button type="button" className="btn band-arrow" aria-label="Previous time of day" title="Previous time of day" onClick={() => step(-1)}>&#8249;</button>
      <select value={band || ""} onChange={e => setBand(e.target.value)}>{list.map(b => <option key={b.key} value={b.key}>{b.label}</option>)}</select>
      <button type="button" className="btn band-arrow" aria-label="Next time of day" title="Next time of day" onClick={() => step(1)}>&#8250;</button>
    </div></label>
    {cur && bandHours(cur) && <span className="band-hours num">{bandHours(cur)}</span>}</div>;
}

// Auto mode now: the pause (for a party or a cleaner), rooms on hold, rooms in their warning
function AutoNow({ d, setD, say }) {
  const a = d.auto_now || {};
  async function pause(body, msg) { try { setD(await api("/api/auto/pause", { method: "PUT", body })); say(msg); } catch (e) { say(e.message, true); } }
  const until = a.paused_until > 0 ? new Date(a.paused_until * 1000).toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" }) : null;
  return <div className="autonow">
    {a.unreadable && <p className="err small-note">The learned model couldn't be read, so Auto is only recording and switches no lights. Relearn from history or Forget everything on the Learning settings page.</p>}
    <div className="row">
      {a.paused ? <>
        <span className="pill bad">Paused{until ? ` until ${until}` : ""}</span>
        <button className="btn primary small" type="button" onClick={() => pause({ resume: true }, "Automation resumed.")}>Resume</button>
      </> : <>
        <span className="pill ok">Running</span>
        <span className="muted small-note">Pause for</span>
        {[[30, "30 min"], [120, "2 h"], [240, "4 h"], [0, "Until resumed"]].map(([m, l]) => <button key={m} className="btn small" type="button" onClick={() => pause({ minutes: m }, m ? `Paused for ${l}.` : "Paused until resumed.")}>{l}</button>)}
      </>}
    </div>
    {arr(a.held).length > 0 && <p className="muted small-note">On hold (someone changed a light): {arr(a.held).map(h => `${h.name} ${h.why === "dark" ? "(kept dark until it's empty)" : h.until_t ? `(until ${new Date(h.until_t * 1000).toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" })} or it's empty)` : ""}`).join(", ")}</p>}
    {arr(a.warn).length > 0 && <p className="muted small-note">Dimmed, about to turn off: {arr(a.warn).map(w => w.name).join(", ")}</p>}
  </div>;
}

// under a room's progress bar: its visits, and the time of day closest to being known (SAMPLES visits, lib/model.lua)
const SAMPLES = 10;
function visitsNote(r, bands) {
  const n = Math.round(r.visits);
  let next = null;
  for (const [key, t] of Object.entries(r.timers || {})) {
    const v = t.visits || 0;
    if (v >= 0.05 && v < SAMPLES && (!next || v > next.v)) next = { key, v };
  }
  const label = next && (arr(bands).find(b => b.key === next.key) || {}).label;
  const vis = `${n} visit${n === 1 ? "" : "s"}`;
  if (!next) return vis;
  return `${vis} · next: ${label || next.key}, ${Math.round(next.v * 10) / 10} of ${SAMPLES}`;
}

function Overview({ d, setD, say, setSheet, names }) {
  async function mode(m, force) {
    try { const r = await api("/api/mode", { method: "PUT", body: { mode: m, force } }); setD(r); setSheet(null);
      say(m === "Record" ? "Recording." : m === "Shadow" ? "Shadow mode: learning, and scoring what it would do." : m === "Auto" ? "Auto mode: lighting the way." : "Back to Setup: recording stopped."); }
    catch (e) {
      if (e.status === 409 && m !== "Setup" && !force) setSheet(<>
        <h3>The setup checks aren't all passing</h3>
        <p className="muted">{e.message}</p>
        <p className="muted">You can start recording anyway. Rooms with problems are learned badly until they're fixed.</p>
        <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Not yet</button><button className="btn primary" type="button" onClick={() => mode(m, true)}>Start anyway</button></div></>);
      else say(e.message, true);
    }
  }
  // Auto switches lights: say so first (and whether the Shadow report thinks it's ready)
  function pick(m) {
    if (m !== "Auto") return mode(m);
    const ready = d.shadow && d.shadow.ready;
    setSheet(<>
      <h3>Switch to Auto mode?</h3>
      <p className="muted">The driver will turn lights on and off by itself: the room people are heading for (each room's Light ahead slider on the Setup tab), the room they're in, and the lights it turned on once a room has emptied. Changing a light by hand puts that room on hold. Rooms with automatic control off are left alone, and it can be paused at any time.</p>
      {!ready && <p className="muted">The Shadow report doesn't say it's ready yet, so some rooms may be lit that nobody walks into, or turned off too soon.</p>}
      <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Not yet</button><button className="btn primary" type="button" onClick={() => mode("Auto")}>Switch to Auto</button></div></>);
  }
  const occ = arr(d.now.occupied).map(id => names[id] || id);
  const rooms = arr(d.rooms).filter(r => r.visits > 0).sort((a, b) => b.visits - a.visits);
  return <>
    <Head title="Overview">What the driver has learned so far. It learns by watching; only in Auto mode does it switch lights itself.</Head>
    <div className="card">
      <h2>Mode</h2>
      <div className="row">
        <div className="seg" role="group" aria-label="Mode">
          {["Setup", "Record", "Shadow", "Auto"].map(m => <button key={m} type="button" aria-pressed={d.mode === m} onClick={() => d.mode !== m && pick(m)}>{m}</button>)}
        </div>
        <span className="muted small-note">{d.mode === "Record" ? `Recording since ${day(d.started_at)}. Every motion and light change is logged and learned from.`
          : d.mode === "Shadow" ? "Learning as in Record, and working out what it would do: see the Shadow report. No lights are switched."
          : d.mode === "Auto" ? "Lighting the room ahead and the room people are in, and turning off the lights it turned on once a room empties. Still learning, and still scored in the Shadow report."
          : "Nothing is recorded in Setup. Start recording once the Setup tab's checks pass."}</span>
      </div>
      {d.mode === "Auto" && <AutoNow d={d} setD={setD} say={say} />}
      <p className="muted small-note" style={{ marginTop: 10 }}>{d.progress.ready && d.mode === "Record" ? "Learning is far enough along to try Shadow mode." : "Setup, then Record for a few weeks, then Shadow until its report says the predictions are good enough, then Auto, which switches the lights."}</p>
    </div>
    <div className="grid2">
      <div className="card">
        <h2>Learning progress</h2>
        <div className="big num">{pct(d.progress.home)}</div>
        <p className="muted small-note">{d.progress.ready ? "Enough is known about the rooms used most to try predictions (Shadow mode)." : `Of the ${Math.round(d.progress.visits)} room visits so far, the share made at times of day the driver knows well. It's ready at 80% and 100 visits.`} A time of day counts as known for a room once it has had {SAMPLES} visits there; under each bar, the one closest.</p>
        <div className="bars">{rooms.slice(0, 10).map(r => <div key={r.id} className="bar"><span>{r.name}</span><i><b style={{ width: pct(r.share) }} /></i><em className="num">{pct(r.share)}</em>
          <small className="muted bar-note">{visitsNote(r, d.bands)}</small></div>)}</div>
      </div>
      <div className="card">
        <h2>Right now</h2>
        <dl className="kv">
          <dt>Occupied</dt><dd className="plain">{occ.length ? occ.join(", ") : "Nobody about"}</dd>
          <dt>Last room</dt><dd className="plain">{d.now.room ? names[d.now.room] || d.now.room : "–"}</dd>
          <dt>Logged today</dt><dd>{d.log.today}<small>events</small></dd>
          <dt>Event log</dt><dd>{d.log.files}<small>days</small></dd>
          <dt>Learning saved</dt><dd className="plain">{d.model.saved ? `${day(d.model.saved)} ${hm(d.model.saved).slice(0, 5)}` : "Not yet"}</dd>
        </dl>
      </div>
    </div>
  </>;
}

// Shadow report: what the driver would have done, and how that compares with what people did (spec phase 3)
function Shadow({ d, setD, say }) {
  const sh = d.shadow || {}, t = sh.totals || {};
  const g = sh.gate || { right: 0.7, unused: 0.5, pred: 20 };
  const per = v => (v == null ? "–" : (Math.round(v * 100) / 100).toFixed(2));
  async function useLevel(lv) {
    try { const r = await api("/api/learning/settings", { method: "PUT", body: { auto: { confidence: lv } } }); setD(r); say(`Prediction Confidence is now ${lv}%. The report fills up again from here.`); } catch (e) { say(e.message, true); }
  }
  const lightDecisions = (t.on_hit || 0) + (t.on_false || 0) + (t.on_miss || 0);
  const hrs = s => (s >= 3600 ? `${Math.round(s / 360) / 10} h` : `${Math.round(s / 60)} min`);
  const days = arr(sh.days);
  const max = Math.max(1, ...days.map(x => x.moves));
  const dayName = k => new Date(k + "T12:00:00").toLocaleDateString(undefined, { weekday: "short" });
  const said = e => {
    const L = arr(e.lights).map(x => x.name + (x.level != null ? ` ${x.level}%` : "")).join(", ");
    if (e.kind === "predict") return <>In {e.from}: expects <b>{e.to}</b> next ({pct(e.p)}){L ? <>, would light the way: {L}</> : null}</>;
    if (e.kind === "right") return <>Went from {e.from} to <b>{e.to}</b>, as expected</>;
    if (e.kind === "wrong") return <>Went from {e.from} to <b>{e.to}</b>; it expected {e.said}</>;
    if (e.kind === "on") return <>Into {e.room}: would turn on {L}</>;
    if (e.kind === "off") return <>{e.room} empty: would turn off {L}</>;
    if (e.kind === "early") return <>Back in {e.room} {Math.round(e.after)} s after it would have turned it off: too early</>;
    if (e.kind === "ahead") return <>In {e.from}: lit <b>{e.room}</b> ahead: {L}</>;
    if (e.kind === "ahead_off") return <>{e.room} lit ahead, but {e.why === "timeout" ? "nobody came" : "they went another way"}: turned off {L}</>;
    if (e.kind === "auto_on") return <>Into {e.room}: turned on {L}</>;
    if (e.kind === "auto_off") return <>{e.room} empty: turned off {L}</>;
    if (e.kind === "warn") return <>{e.room} empty: dimmed {L} before turning off</>;
    if (e.kind === "came_back") return <>Back in {e.room} during the warning: lights back on, and it waits longer next time</>;
    if (e.kind === "walked_out") return <>Left {e.room} after turning it dark: the next visit turns its lights on</>;
    if (e.kind === "dark_end") return <>{e.room} turned dark by hand: it counts as empty now, and the next motion there turns its lights on</>;
    if (e.kind === "fan_off") return <>{e.room} empty {Math.round(e.after || 0)} min: extract fan turned off ({L})</>;
    if (e.kind === "stayed_on") return <>{e.room} empty: {e.why}</>;
    if (e.kind === "dark") return <>Into {e.room}: stayed dark, {e.why}</>;
    if (e.kind === "hold") return <>{e.room}: a light changed by hand, on hold{e.why === "dark" ? " (kept dark until it's empty)" : ""}</>;
    return e.kind;
  };
  const good = ["right", "predict", "on", "off", "ahead", "auto_on", "auto_off", "fan_off"];
  return <>
    <Head title="Shadow report">In Shadow mode the driver decides what it would do at each move and visit, without switching anything, then checks that against what people did. These are the last 7 days.</Head>
    {!sh.active && !t.moves && <div className="card"><h2>Not run yet</h2><p className="muted">Switch Mode to Shadow on the Overview once learning is far enough along. It keeps learning while it scores itself.</p></div>}
    <div className={"card verdict " + (sh.ready ? "ok" : "bad")}>
      <b>{sh.ready ? "Good enough for Auto mode" : "Not ready for Auto mode yet"}</b>
      <span className="muted">Auto mode needs, in each of the main rooms (the ones most moves start from), the next room right at least {pct(g.right)} of the time, and no more than {g.unused} rooms predicted for nobody per prediction; over {g.pred} or more predictions.{sh.pending ? ` Now: in ${sh.pending.from}, it expects ${sh.pending.to} next (${pct(sh.pending.p)}).` : ""}</span>
    </div>
    <div className="tiles">
      <div className="card tile"><h2>Next room right</h2><div className="big num">{t.score != null ? pct(t.score) : "–"}</div><p className="muted small-note">{t.pred || 0} predictions; it was sure enough to predict {t.coverage != null ? pct(t.coverage) : "–"} of {t.moves || 0} moves.</p></div>
      <div className="card tile"><h2>Lights on, as people wanted</h2><div className="big num">{lightDecisions ? pct((t.on_hit || 0) / lightDecisions) : "–"}</div><p className="muted small-note">{t.on_hit || 0} right, {t.on_false || 0} it would have turned on for nobody, {t.on_miss || 0} people turned on that it wouldn't have.</p></div>
      <div className="card tile"><h2>Turned off too early</h2><div className="big num">{t.vac ? pct((t.early || 0) / t.vac) : "–"}</div><p className="muted small-note">{t.early || 0} of {t.vac || 0} empty rooms: someone was back within 2 minutes of it turning the lights off.</p></div>
      <div className="card tile"><h2>Light time saved</h2><div className="big num">{hrs(t.saved || 0)}</div><p className="muted small-note">Lights left on in empty rooms that it would have turned off.</p></div>
    </div>
    {(d.mode === "Auto" || t.ahead > 0) && <div className="tiles">
      <div className="card tile"><h2>Rooms lit ahead, walked into</h2><div className="big num">{t.ahead ? pct((t.ahead_used || 0) / t.ahead) : "–"}</div><p className="muted small-note">Auto mode: {t.ahead || 0} rooms lit ahead, {t.ahead_used || 0} walked into, {t.ahead_off || 0} turned off again unused. Move a room's Light ahead slider left if it's lit for nobody too often.</p></div>
      <div className="card tile"><h2>Switched by Auto</h2><div className="big num">{(t.auto_on || 0) + (t.auto_off || 0)}</div><p className="muted small-note">{t.auto_on || 0} rooms turned on as people came in, {t.auto_off || 0} turned off once empty; {t.came_back || 0} times someone came back during the warning; {t.holds || 0} rooms put on hold by hand.</p></div>
    </div>}
    <div className="grid2">
      <div className="card"><h2>Each day</h2>
        <div className="daybars">{days.map(x => <div key={x.date} className="daybar" title={`${x.moves} moves, ${x.pred} predicted, ${x.right} right`}>
          <i><b style={{ height: `${(x.moves / max) * 100}%` }} /><em style={{ height: `${(x.right / max) * 100}%` }} /></i>
          <span className="num">{x.pred ? pct(x.right / x.pred) : "–"}</span><small>{dayName(x.date)}</small></div>)}</div>
        <p className="muted small-note">Bar height: moves that day; the bright part, the ones it predicted right.</p></div>
      <div className="card table-card"><h2>By room</h2>
        {arr(sh.rooms).length ? <table><thead><tr><th>From</th><th>Predictions</th><th>Right</th><th title="Rooms it predicted that nobody went to, per prediction">For nobody</th></tr></thead>
          <tbody>{arr(sh.rooms).map(r => <tr key={r.id}><td><b>{r.name}</b>{r.main && <span className="chip" title="main room">main</span>}</td><td className="num">{r.pred}</td>
            <td className={"num" + (r.main && r.low ? " err" : "")}>{pct(r.share)}</td>
            <td className={"num" + (r.main && r.wasteful ? " err" : "")}>{per(r.per)}</td></tr>)}</tbody></table>
          : <p className="muted">No predictions yet.</p>}
        <p className="muted small-note">For nobody: rooms it predicted (and would light ahead) that nobody went to, per prediction. Two rooms predicted and one right is 1.</p></div>
    </div>
    <WhatIf sh={sh} g={g} per={per} useLevel={useLevel} />
    <div className="card table-card"><h2>Latest decisions</h2>
      {arr(sh.recent).length ? <table><tbody>{arr(sh.recent).slice(0, 40).map((e, i) => <tr key={i}>
        <td className="num">{hm(e.t).slice(0, 5)}</td><td><span className={"chip " + (e.kind === "wrong" || e.kind === "early" ? "bad" : good.includes(e.kind) ? "ok" : "")}>{{ predict: "expects", right: "right", wrong: "wrong", on: "would turn on", off: "would turn off", early: "too early", ahead: "lit ahead", ahead_off: "unused", auto_on: "turned on", auto_off: "turned off", warn: "warning", came_back: "came back", hold: "on hold", walked_out: "left dark", dark_end: "turned dark", dark: "stayed dark", stayed_on: "stayed on", fan_off: "fan off" }[e.kind] || e.kind}</span></td>
        <td>{said(e)}{e.ctl_off ? <span className="muted"> (control off: not done)</span> : null}</td></tr>)}</tbody></table>
        : <p className="muted">{sh.active ? "Nothing decided since the driver started." : "Only kept while in Shadow mode."}</p>}</div>
  </>;
}

// What if: the same moves, scored as if Prediction Confidence were each level for every room (spec phase 3, 0.4.7)
function WhatIf({ sh, g, per, useLevel }) {
  const w = arr(sh.whatif);
  if (!w.length) return null;
  const any = w.some(x => x.pred > 0);
  const best = w.filter(x => x.ready).sort((a, b) => (b.coverage || 0) - (a.coverage || 0))[0];
  return <div className="card table-card"><h2>What if it were more or less sure</h2>
    <p className="muted small-note">The same moves, scored as if Predict only when this sure were each level, for every room (Light ahead sliders left out). Lower: it predicts more often and may light two or three rooms, so more are right but more are lit for nobody.</p>
    {any ? <table><thead><tr><th>When this sure</th><th>Moves predicted</th><th>Right</th><th>For nobody</th><th>Main rooms</th><th>Auto</th><th /></tr></thead>
      <tbody>{w.map(x => <tr key={x.level} className={x.level === sh.confidence ? "now" : ""}>
        <td className="num"><b>{x.level}%</b>{x.level === sh.confidence && <span className="chip">now</span>}</td>
        <td className="num">{x.coverage != null ? pct(x.coverage) : "–"} <span className="muted">({x.pred})</span></td>
        <td className="num">{x.score != null ? pct(x.score) : "–"}</td>
        <td className="num">{per(x.per)}</td>
        <td className="small-note">{arr(x.main).map((r, i) => <span key={r.id}>{i ? " · " : ""}<span className={r.low || r.wasteful ? "err" : ""}>{r.name} {pct(r.share)} ({per(r.per)})</span></span>)}</td>
        <td>{x.pred < g.pred ? <span className="chip">too few</span> : <span className={"chip " + (x.ready ? "ok" : "bad")}>{x.ready ? "would pass" : "not yet"}</span>}</td>
        <td>{x.level !== sh.confidence && <button className="btn small" type="button" onClick={() => useLevel(x.level)}>Use</button>}</td></tr>)}</tbody></table>
      : <p className="muted">Nothing scored yet: this starts with the next moves in Shadow or Auto mode.</p>}
    {any && <p className="muted small-note">Main rooms: right (for nobody per prediction), in red where it misses the gate. {best ? `Of the levels that would pass, ${best.level}% predicts the most moves (${pct(best.coverage)}).` : "No level passes yet."} Use sets Prediction Confidence; rooms with their own Light ahead slider keep it.</p>}
  </div>;
}

const ROOM_COLS = [["Room"], ["Visits"], ["Light"], ["Turned on", "How often people turned it on in visits here at this time of day"],
  ["Learned", "The level learned from how people set it here at this time of day"], ["Level used"], ["Counts as empty after"], ["Dwell time"]];
function Rooms({ d, band, setBand, say, setSheet, load }) {
  // the header (title, Time of day and the column headings) stays at the top while the rooms scroll under it
  // (0.6.18). The headings are drawn in it, over the table's own columns: measured from the table's (hidden) headings
  const tableRef = useRef(null), colsRef = useRef(null);
  const [cols, setCols] = useState([]);
  useEffect(() => {
    const table = tableRef.current, box = colsRef.current;
    if (!table || !box) return;
    const measure = () => {
      const b = box.getBoundingClientRect();
      const next = [...table.querySelectorAll("thead th")].map(th => { const r = th.getBoundingClientRect(); return { left: Math.round(r.left - b.left), width: Math.round(r.width) }; });
      setCols(c => JSON.stringify(c) === JSON.stringify(next) ? c : next);
    };
    measure();
    const ro = typeof ResizeObserver !== "undefined" ? new ResizeObserver(measure) : null;
    if (ro) { ro.observe(table); ro.observe(box); } else window.addEventListener("resize", measure);
    return () => { if (ro) ro.disconnect(); else window.removeEventListener("resize", measure); };
  });
  function forget(r) {
    setSheet(<><h3>Forget {r.name}?</h3><p className="muted">Everything learned about {r.name} goes: its visits, lights, timers and the moves into and out of it. The event log is kept, so Relearn from history can bring it back.</p>
      <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button>
        <button className="btn danger" type="button" onClick={async () => { setSheet(null); try { await api("/api/learning/forget", { method: "POST", body: { room: r.id } }); await load(); say(`Forgot ${r.name}.`); } catch (e) { say(e.message, true); } }}>Forget</button></div></>);
  }
  // a light's level here at this time of day, set by hand ("" = back to the learned level)
  async function setLevel(r, x, v, all) {
    try {
      await api("/api/levels", { method: "PUT", body: { room: r.id, light: x.light, band, level: v === "" ? null : Number(v), all: !!all } });
      await load();
      if (all) return say(`${x.name} in ${r.name}: ${v === "" ? "learned level" : v === "0" ? "stays off" : `${v}%`} at every time of day.`);
      say(v === "" ? `${x.name} in ${r.name}: back to its learned level.` : v === "0" ? `${x.name} in ${r.name} now stays off at this time of day.` : `${x.name} in ${r.name} now turns on at ${v}% at this time of day.`);
    } catch (e) { say(e.message, true); }
  }
  // a room's times at this time of day, set by hand ("" = back to learned, or to its Setup panel's dwell)
  async function setTime(r, what, v, all) {
    try {
      await api("/api/room-times", { method: "PUT", body: { room: r.id, band, what, minutes: v === "" ? null : Number(v), all: !!all } });
      await load();
      const m = Number(v);
      if (all) return say(`${r.name}: ${what === "empty" ? "counts as empty after" : "dwell time"} ${v === "" ? (what === "empty" ? "learned" : "from its Setup panel") : m === 0 ? "none" : dur(m * 60)} at every time of day.`);
      say(what === "empty"
        ? (v === "" ? `${r.name}: counts as empty after its learned time again.` : `${r.name} now counts as empty after ${dur(m * 60)} still at this time of day.`)
        : (v === "" ? `${r.name}: dwell time from its Setup panel again.` : m === 0 ? `${r.name}: no dwell time at this time of day.` : `${r.name} now stays occupied at least ${dur(m * 60)} at this time of day.`));
    } catch (e) { say(e.message, true); }
  }
  // the choice shown for this time of day, for every time of day (asks first: it replaces what's set at the others)
  const bandName = (arr(d.bands).find(b => b.key === band) || {}).label || "this time of day";
  function toAll(what, shown, go) {
    setSheet(<><h3>Apply to every time of day?</h3><p className="muted">{what}: <b>{shown}</b>, as for {bandName}, at every time of day. This replaces what's chosen at the other times of day.</p>
      <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button>
        <button className="btn primary" type="button" onClick={() => { setSheet(null); go(); }}>Apply to all</button></div></>);
  }
  const AllBtn = ({ label, onClick }) => <button type="button" className="btn small all-btn" title="Use this choice at every time of day" aria-label={label} onClick={onClick}>All times</button>;
  const choices = (list, cur) => [...new Set([...list, ...(cur != null ? [cur] : [])])].sort((a, b) => a - b);
  return <>
    <div className="sticky-head">
      <Head title="Rooms">For one time of day: how often each room is used, which lights people turn on there and at what level, how long a still room counts as occupied, and its dwell time.</Head>
      <BandPicker d={d} band={band} setBand={setBand} />
      <div className="col-heads" ref={colsRef} aria-hidden="true">{ROOM_COLS.map((c, i) => cols[i] ? <span key={c[0]} title={c[1]} style={{ left: cols[i].left, width: cols[i].width }}>{c[0]}</span> : null)}</div>
    </div>
    <div className="card table-card rooms-card">
      <table className="rooms-table" ref={tableRef}>
        <thead><tr>{ROOM_COLS.map(c => <th key={c[0]} title={c[1]}>{c[0]}</th>)}</tr></thead>
        {arr(d.rooms).map(r => {
          const t = (r.timers || {})[band] || {};
          // the same order at every time of day: by name, then id
          const links = arr(r.links).filter(x => x.band === band)
            .sort((a, b) => String(a.name || "").localeCompare(String(b.name || ""), undefined, { numeric: true, sensitivity: "base" }) || String(a.light).localeCompare(String(b.light)));
          const span = Math.max(1, links.length);
          const roomCells = <>
            <td rowSpan={span} className="room-cell"><b>{r.name}</b>{r.occupied && <div><span className="chip ok" style={{ marginLeft: 0 }}>occupied</span></div>}
              <div><button type="button" className="forget-btn" onClick={() => forget(r)} aria-label={`Forget ${r.name}`}>Forget…</button></div></td>
            <td rowSpan={span} className="num">{n1(t.visits || 0)}</td></>;
          const timeCells = <>
            <td rowSpan={span}><div className="pick-row">{t.s ? <select className="level-pick time-pick" value={t.set != null ? String(t.set) : ""} aria-label={`${r.name}: counts as empty after`} onChange={e => setTime(r, "empty", e.target.value)}
                title="How long the room may be still before it counts as empty at this time of day: learned from how long people sit still here, or the time you choose">
                <option value="">{t.learned ? `Learned: ${dur(t.s)}` : `Default: ${dur(t.s)}`}</option>
                {choices([1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240], t.set).map(v => <option key={v} value={String(v)}>{`Set: ${dur(v * 60)}`}</option>)}
              </select> : "–"}
              {t.s ? <AllBtn label={`${r.name}: this empty-after time at every time of day`} onClick={() => toAll(`${r.name}, counts as empty after`, t.set == null ? "learned" : `Set: ${dur(t.set * 60)}`, () => setTime(r, "empty", t.set == null ? "" : String(t.set), true))} /> : null}</div>
              {t.dwell * 60 > (t.set != null ? t.set * 60 : t.s || 0) && <div className="cell-note">stays {dur(t.dwell * 60)}: its dwell time is longer</div>}
              {r.until_exit != null && <div className="cell-note">once they've left (up to {dur(r.until_exit * 60)}){r.waiting && <span className="chip ok">waiting for them to leave</span>}</div>}</td>
            <td rowSpan={span}><div className="pick-row"><select className="level-pick time-pick" value={t.dwell_set != null ? String(t.dwell_set) : ""} aria-label={`${r.name}: dwell time`} onChange={e => setTime(r, "dwell", e.target.value)}
                title="The shortest time the room stays occupied after its last motion, for people who sit still here: from the room's Setup panel, or the time you choose for this time of day">
                <option value="">{r.dwell ? `Setup: ${dur(r.dwell * 60)}` : "Setup: none"}</option>
                {choices([0, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240], t.dwell_set).map(v => <option key={v} value={String(v)}>{v === 0 ? "Set: none" : `Set: ${dur(v * 60)}`}</option>)}
              </select>
              <AllBtn label={`${r.name}: this dwell time at every time of day`} onClick={() => toAll(`${r.name}, dwell time`, t.dwell_set == null ? "from its Setup panel" : t.dwell_set === 0 ? "Set: none" : `Set: ${dur(t.dwell_set * 60)}`, () => setTime(r, "dwell", t.dwell_set == null ? "" : String(t.dwell_set), true))} /></div></td></>;
          const lightCells = (x, inner) => <>
            <td className={"light-name" + (inner ? " inner" : "")}><span className={x.linked ? "strong" : ""}>{x.name}</span>{x.linked && <span className="chip ok" title={x.learned === false ? "Linked because its level is set: Auto turns it on here at this time of day" : "Linked: people turn it on in most visits here at this time of day"}>{x.learned === false ? "linked (set)" : "linked"}</span>}</td>
            <td className={"num" + (inner ? " inner" : "")}>{x.n > 0 ? <>{pct(x.p)} <span className="muted">of {n1(x.n)}</span></> : <span className="muted" title="Not turned on by people in this room at this time of day yet">not yet</span>}</td>
            <td className={inner ? "inner" : ""}>{x.level ? <span className={"chip learned" + (x.set != null ? " over" : "")} style={{ marginLeft: 0 }} title={x.set != null ? `Learned ${x.level}%, but the level set by hand is used` : `Learned from how people set it: ${x.level}%`}>{x.level}%</span> : <span className="muted">–</span>}</td>
            <td className={inner ? "inner" : ""}><div className="pick-row"><select className={"level-pick" + (x.set != null ? " is-set" : "")} value={x.set != null ? String(x.set) : ""} aria-label={`${x.name}: level in ${r.name}`} onChange={e => setLevel(r, x, e.target.value)}
                title="The level it turns on to here at this time of day: learned from how people set it, or the level you choose">
                <option value="">{x.level ? `Learned: ${x.level}%` : "Learned: not yet"}</option>
                {[...new Set([0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100, ...(x.set != null ? [x.set] : [])])].sort((a, b) => a - b).map(v => <option key={v} value={String(v)}>{v === 0 ? "Set: 0% (stays off)" : `Set: ${v}%`}</option>)}
              </select>
              <AllBtn label={`${x.name} in ${r.name}: this level at every time of day`} onClick={() => toAll(`${x.name} in ${r.name}`, x.set == null ? "learned level" : x.set === 0 ? "Set: 0% (stays off)" : `Set: ${x.set}%`, () => setLevel(r, x, x.set == null ? "" : String(x.set), true))} /></div></td></>;
          return <tbody key={r.id} className="room-group">
            {links.length ? links.map((x, i) => <tr key={x.light}>{i === 0 && roomCells}{lightCells(x, i < links.length - 1)}{i === 0 && timeCells}</tr>)
              : <tr>{roomCells}<td colSpan={4} className="muted">No lights in this room on the plan</td>{timeCells}</tr>}
          </tbody>;
        })}
      </table>
    </div>
    <p className="muted small-note">Every light and scene placed in a room on the plan is listed, so you can set its level before anything is learned. <b>Turned on</b>: how often people turned the light on in visits there at that time of day. <b>Learned</b>: the level learned from how people set it, kept even while you use your own (then shown dimmed). A light is <b>linked</b> to a room once people turned it on in at least 70% of 8 or more visits at that time of day. Counts fade by half every {d.settings.fade_days} days, so they can show fractions.
      Each light's level is learned from how people set it; choose <b>Set</b> to have Auto mode use your level instead at this time of day (lighting the way uses the lower of it and the path level). Choosing a <b>Set</b> level also links the light (<b>linked (set)</b>), so Auto turns it on here at this time of day even before it has learned to. <b>Set: 0%</b> keeps that light off here at this time of day; visits then don't count against it, so its link is kept for when you go back to Learned.<br />
      <b>Counts as empty after</b>: how long the room may be still (no motion) before it counts as empty, learned from how long people sit still there. <b>Dwell time</b>: the shortest time the room stays occupied after its last motion, whatever was learned; it comes from the room's Setup panel. The longer of the two applies. Choose <b>Set</b> on either to use your own time instead at this time of day, and the first choice to go back. <b>All times</b> beside any picker uses its choice at every time of day.</p>
  </>;
}

function Routes({ d, band, setBand, names }) {
  const nm = id => names[id] || id;
  const list = arr(d.routes).filter(r => r.band === band);
  const one = list.filter(r => !r.prev), two = list.filter(r => r.prev);
  return <>
    <Head title="Routes">The moves people make from room to room through the doors, archways and stairs on the plan, for one time of day.</Head>
    <BandPicker d={d} band={band} setBand={setBand} />
    <div className="grid2">
      <div className="card"><h2>From one room to the next</h2>
        {one.length ? <ul className="routes">{one.map((r, i) => <li key={i}><span>{nm(r.from)} <b>→</b> {nm(r.to)}</span><span className="num muted">{pct(r.p)} · {n1(r.n)} times</span></li>)}</ul>
          : <p className="muted">No moves at this time of day yet.</p>}</div>
      <div className="card"><h2>After two rooms</h2>
        {two.length ? <ul className="routes">{two.map((r, i) => <li key={i}><span>{nm(r.prev)}, then {nm(r.from)} <b>→</b> {nm(r.to)}</span><span className="num muted">{pct(r.p)} of {n1(r.total)}</span></li>)}</ul>
          : <p className="muted">Shown once a pair of rooms has 10 moves after it. Predictions use these when they can, as they say more than one room alone.</p>}</div>
    </div>
  </>;
}

function Devices({ d }) {
  const detail = x => {
    if (x.state === "ready") return `Ready since ${day(x.ready_at)}`;
    if (x.kind === "light") return "Learning: needs 8 visits to its room at one time of day";
    if (x.checks > 0) return `Learning: agrees with the room's other sensor ${pct(x.agree / x.checks)} of ${x.checks} times (needs 85% of 20, over 2 days)`;
    return `Learning: ${x.starts} of 20 motion reports`;
  };
  // a motion sensor's hold time: how long it keeps showing motion after it last saw someone
  const hold = x => {
    if (x.kind !== "sensor") return "";
    if (x.hold != null) return `${x.hold} s (set)`;
    const h = x.held || {};
    if (h.s == null) return `Learning (${h.n || 0} of ${h.need || 20})`;
    return h.s <= 5 ? `Fast: ${h.s} s` : `${h.s} s`;
  };
  return <>
    <Head title="Devices">Each light and sensor on the plan learns on its own, so devices added later can join a home that is already learned. Hold: how long a motion sensor keeps showing motion after it last saw someone (a battery sensor often 30 s or more, a wired one a few seconds), learned from its reports or set on the Setup tab.</Head>
    <div className="card table-card"><table>
      <thead><tr><th>Device</th><th>Kind</th><th>State</th><th>Since</th><th>Hold</th><th /></tr></thead>
      <tbody>{arr(d.devices).map(x => <tr key={x.kind + x.id}>
        <td><b>{x.name}</b></td><td>{x.kind === "light" ? "Light" : "Motion sensor"}</td>
        <td><span className={"chip " + (x.state === "ready" ? "ok" : "warn")}>{x.state === "ready" ? "Ready" : "Learning"}</span></td>
        <td className="num">{day(x.since)}</td><td className="num">{hold(x)}</td><td className="small-note muted">{detail(x)}</td></tr>)}</tbody>
    </table></div>
  </>;
}

function Log({ d, load, say }) {
  const kb = Math.round(d.log.bytes / 1024);
  const [busy, setBusy] = useState(false);
  const [at, setAt] = useState(Date.now());
  useEffect(() => { setAt(Date.now()); }, [d]);   // the page also refreshes by itself every 10 s
  async function refresh() {
    setBusy(true);
    try { await load(); setAt(Date.now()); } catch (e) { say(e.message, true); } finally { setBusy(false); }
  }
  return <>
    <Head title="Event log">Every motion and light change while recording, kept for 30 days. Who changed a light decides whether it counts: only changes by a person teach the driver what people want.</Head>
    <div className="row"><button type="button" className="btn" onClick={refresh} disabled={busy}>{busy ? "Refreshing…" : "Refresh"}</button>
      <span className="muted small-note">Updated {new Date(at).toLocaleTimeString()}. It also refreshes by itself every 10 seconds.</span></div>
    <div className="card"><h2>Kept</h2><p className="muted">{d.log.files} day{d.log.files === 1 ? "" : "s"}, {kb} KB, {d.log.today} events today. Learned from {Math.round(d.model.events)} visits and moves.</p></div>
    <div className="card table-card"><h2>Latest</h2>
      {arr(d.recent).length ? <table>
        <thead><tr><th>Time</th><th>Device</th><th>What</th><th>Who</th></tr></thead>
        <tbody>{arr(d.recent).map((e, i) => <tr key={i}>
          <td className="num">{new Date(e.t * 1000).toDateString() === new Date().toDateString() ? hm(e.t) : `${day(e.t)} ${hm(e.t)}`}</td><td>{e.name}</td>
          <td>{e.what === "light" ? <span className="num">{e.prev}% → {e.level}%</span> : e.what === "motion" ? <b className="motion-word">Motion</b>
            : e.what === "stayed dark" || e.what === "stayed on" ? <><b className="decision-word">{e.what === "stayed dark" ? "Stayed dark" : "Stayed on"}</b><br /><small className="muted">{e.why}</small></>
            : e.what === "open" ? "Opened" : e.what === "closed" ? "Closed" : e.what === "scene on" ? "Scene ran" : e.what === "scene off" ? "Scene off" : "Clear"}</td>
          <td className="small-note">{e.who ? (e.who === "person" && e.together ? "A person (with other lights in the room)" : WHO[e.who] || e.who) : ""}</td></tr>)}</tbody>
      </table> : <p className="muted">Nothing logged since the driver started{d.mode === "Record" ? "" : " (it only logs while recording)"}.</p>}
    </div>
  </>;
}

function LearnSettings({ d, setD, say, setSheet, load }) {
  const s = d.settings;
  const [bands, setBands] = useState(arr(s.bands).map(b => ({ ...b })));
  async function put(body, msg) {
    try { const r = await api("/api/learning/settings", { method: "PUT", body }); setD(r); say(msg || "Saved."); } catch (e) { say(e.message, true); }
  }
  async function relearn() {
    setSheet(null);
    try { await api("/api/learning/relearn", { method: "POST" }); await load(); say("Relearning from the event log…"); } catch (e) { say(e.message, true); }
  }
  async function forgetAll() {
    setSheet(null);
    try { await api("/api/learning/forget", { method: "POST", body: { all: true } }); await load(); say("Everything learned is forgotten. The event log is kept."); } catch (e) { say(e.message, true); }
  }
  return <>
    <Head title="Learning settings">How the driver weighs what it has seen. These save straight away.</Head>
    <div className="card form-grid">
      <label className="f"><span>Forget half of it every (days)</span>
        <input type="number" min="7" max="120" defaultValue={s.fade_days} onBlur={e => Number(e.target.value) !== s.fade_days && put({ fade_days: Number(e.target.value) })} />
        <small className="muted">So a new routine (school holidays, a new job) takes over in a few weeks. Also the Learning Fade property.</small></label>
      <label className="f"><span>A still room counts as empty after at least (min)</span>
        <input type="number" min="1" max="120" defaultValue={s.vacancy_min} onBlur={e => Number(e.target.value) !== s.vacancy_min && put({ vacancy_min: Number(e.target.value) })} /></label>
      <label className="f"><span>…and at most (min)</span>
        <input type="number" min="1" max="120" defaultValue={s.vacancy_max} onBlur={e => Number(e.target.value) !== s.vacancy_max && put({ vacancy_max: Number(e.target.value) })} />
        <small className="muted">In between, each room learns its own time from how long people sit still there.</small></label>
    </div>
    <div className="card form-grid">
      <label className="f"><span>Predict only when this sure (%)</span>
        <input type="number" min="10" max="95" defaultValue={d.auto.confidence} onBlur={e => Number(e.target.value) !== d.auto.confidence && put({ auto: { confidence: Number(e.target.value) } })} />
        <small className="muted">Higher: fewer predictions, more of them right. Lower: more rooms lit ahead at once. The Shadow report's What if table shows each level. Also the Prediction Confidence property.</small></label>
      <label className="f"><span>Path light in the evening (%)</span>
        <input type="number" min="0" max="100" defaultValue={d.auto.path_evening} onBlur={e => Number(e.target.value) !== d.auto.path_evening && put({ auto: { path_evening: Number(e.target.value) } })} />
        <small className="muted">How bright the room ahead is lit, evenings (and early mornings use the night level).</small></label>
      <label className="f"><span>Path light at night (%)</span>
        <input type="number" min="0" max="100" defaultValue={d.auto.path_night} onBlur={e => Number(e.target.value) !== d.auto.path_night && put({ auto: { path_night: Number(e.target.value) } })} />
        <small className="muted">Late, night and early. 0 turns it off.</small></label>
      <label className="f"><span>Path light in the daytime (%)</span>
        <input type="number" min="0" max="100" defaultValue={d.auto.path_day ?? 0} onBlur={e => Number(e.target.value) !== d.auto.path_day && put({ auto: { path_day: Number(e.target.value) } })} />
        <small className="muted">The other bands (morning, afternoon). 0, the default: no path light in daylight. Never brighter than the room's usual level.</small></label>
      <label className="f"><span>Path timeout (s)</span>
        <input type="number" min="15" max="900" defaultValue={d.auto.ahead_s ?? 45} onBlur={e => Number(e.target.value) !== d.auto.ahead_s && put({ auto: { ahead_s: Number(e.target.value) } })} />
        <small className="muted">A room lit ahead that nobody walks into by then goes off again; sooner if they go another way.</small></label>
      <label className="f"><span>Path lights on switches</span>
        <select value={d.auto.path_switches ? "yes" : "no"} onChange={e => put({ auto: { path_switches: e.target.value === "yes" } })}><option value="no">No</option><option value="yes">Yes</option></select>
        <small className="muted">A light that is only on or off can't be lit dimly ahead: by default it waits until someone is in the room.</small></label>
      <label className="f"><span>Ramp time (s)</span>
        <input type="number" min="0" max="10" defaultValue={d.auto.ramp_s ?? 2} onBlur={e => Number(e.target.value) !== d.auto.ramp_s && put({ auto: { ramp_s: Number(e.target.value) } })} /></label>
    </div>
    <div className="card form-grid">
      <label className="f"><span>Turn off rooms that empty</span>
        <select value={d.auto.off_empty === false ? "no" : "yes"} onChange={e => put({ auto: { off_empty: e.target.value === "yes" } })}><option value="yes">Yes</option><option value="no">No</option></select>
        <small className="muted">Once a room has been still for its vacancy time: the lights the driver turned on there (every light, in a room with Vacancy applies to all lights).</small></label>
      <label className="f"><span>Warning before off (s)</span>
        <input type="number" min="0" max="120" defaultValue={d.auto.warn_s ?? 20} onBlur={e => Number(e.target.value) !== d.auto.warn_s && put({ auto: { warn_s: Number(e.target.value) } })} />
        <small className="muted">The lights dim to half first. Motion in that time brings them back, and the room waits longer next time. 0: straight off.</small></label>
      <label className="f"><span>Hold after a change by hand (min)</span>
        <input type="number" min="1" max="240" defaultValue={d.auto.hold_min ?? 30} onBlur={e => Number(e.target.value) !== d.auto.hold_min && put({ auto: { hold_min: Number(e.target.value) } })} />
        <small className="muted">Changing a light puts its room on hold: nothing turned on or off there for this long, or until the room is empty. Every light turned off by hand in an occupied room: it counts as empty, and the next motion lights it again, or (bedrooms, and rooms set to on their Setup panel) it stays dark until it's empty.</small></label>
      <label className="f"><span>Stay off after turned off by hand (s)</span>
        <input type="number" min="0" max="120" defaultValue={d.auto.quiet_s ?? 10} onBlur={e => Number(e.target.value) !== d.auto.quiet_s && put({ auto: { quiet_s: Number(e.target.value) } })} />
        <small className="muted">Time to walk out after turning a room's lights off: motion there in this time doesn't turn them back on. If they leave the room dark, their next visit is a new one, with the lights on as usual. 0: off. Also the Manual Off Delay property.</small></label>
    </div>
    <p className="muted small-note">How readily each room is lit ahead is its own Light ahead slider, on the room's panel on the Setup tab, with its Automation, Night mode and Only after dark settings. Rooms left on the home's setting use Predict only when this sure.</p>
    <div className="card"><h2>Times of day</h2>
      <p className="muted small-note">Everything is learned separately for each band, on weekdays and at weekends. Changing them takes effect from now; Relearn from history applies them to the past too.</p>
      <table className="bands"><thead><tr><th>Name</th><th>Starts at</th></tr></thead><tbody>
        {bands.map((b, i) => <tr key={i}><td><input type="text" value={b.name} maxLength={20} onChange={e => setBands(bands.map((x, j) => j === i ? { ...x, name: e.target.value } : x))} /></td>
          <td><select value={b.from} disabled={i === 0} onChange={e => setBands(bands.map((x, j) => j === i ? { ...x, from: Number(e.target.value) } : x))}>
            {Array.from({ length: 24 }, (_, h) => <option key={h} value={h}>{String(h).padStart(2, "0")}:00</option>)}</select></td></tr>)}
      </tbody></table>
      <div className="row"><button className="btn primary small" type="button" onClick={() => put({ bands }, "Times of day saved.")}>Save times of day</button></div>
    </div>
    <div className="card"><h2>Start again</h2>
      <div className="row">
        <button className="btn" type="button" disabled={!!d.relearn} onClick={() => setSheet(<><h3>Relearn from history?</h3><p className="muted">The driver rebuilds what it has learned from the {d.log.files} days in the event log, using the floorplan and settings as they are now. Older days count for less, as they always do.</p>
          <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button><button className="btn primary" type="button" onClick={relearn}>Relearn</button></div></>)}>Relearn from history…</button>
        <button className="btn danger" type="button" onClick={() => setSheet(<><h3>Forget everything learned?</h3><p className="muted">Every room, light, route and timer starts again from nothing. The event log is kept, so Relearn from history can still bring it back.</p>
          <div className="row"><button className="btn" type="button" onClick={() => setSheet(null)}>Cancel</button><button className="btn danger" type="button" onClick={forgetAll}>Forget everything</button></div></>)}>Forget everything…</button>
      </div>
    </div>
  </>;
}

createRoot(document.getElementById("root")).render(<App />);
