// The floorplan canvas: draws one floor (picture, grid, rooms, openings, lights, sensors and their live state)
// and turns pointer input into edits. All coordinates are metres; the view is { x, y, z } with z pixels per metre.
import React, { useEffect, useLayoutEffect, useRef, useState } from "react";
import { snapTo, round, centroid, nearestWall, roomAt, roomsNear, coveredRooms, coveragePath, newId, inPolygon, openPlanPairs, openPlanGroups, spaceAt, sensorPoint } from "./geom.js";

export const ROOM_COLORS = ["#6c8ebf", "#82b366", "#d79b00", "#b85450", "#9673a6", "#3d9c9c", "#c27ba0", "#8c8c3c"];
export const devKey = d => `${d.kind}:${d.id}`;
// how lights or sensors are shown: false (hidden), "both" (the device and its name), "device" (no name), "name" (the
// name in place of the device). true (older saved choices) is "both".
export const showMode = v => (v === false ? null : v === "device" || v === "name" ? v : "both");
// how a room's automatic control shows on its name: "pill" (the name in a pill, green outline or filled red / amber) or
// "caption" (a dot before the name and its state under it); false: not shown
export const ctlMode = v => (v === false ? null : v === "caption" ? "caption" : "pill");
const CTL_TEXT = { on: "Auto on", off: "Auto off", home: "Home off" };
// an opening's width in metres: as set, or the usual for its type
export const openingWidth = o => Number(o.width) > 0 ? Number(o.width) : o.type === "stairs" ? 1.0 : o.type === "arch" ? 1.2 : o.type === "sliding" ? 1.6 : o.type === "garage" ? 2.4 : 0.9;

// where a light belongs and what a sensor covers, after it moved or the rooms changed
export function settleDevice(fp, d, pairsByFloor) {
  const rooms = fp.rooms.filter(r => r.floor === d.floor);
  if (d.kind === "contact") {
    // on the nearest door (within 80 cm) unless chosen by hand; otherwise in the room it's in
    if (d.opening_auto !== false) {
      let best = null;
      for (const o of fp.openings) if (o.floor === d.floor) { const k = Math.hypot(o.x - d.x, o.y - d.y); if (k <= 0.8 && (!best || k < best.k)) best = { o, k }; }
      d.opening = best ? best.o.id : null;
    } else if (d.opening && !fp.openings.some(o => o.id === d.opening)) d.opening = null;
    const r = roomAt([d.x, d.y], rooms); d.room = d.opening ? null : (r ? r.id : null);
    return d;
  }
  if (d.kind === "fan") { const r = roomAt([d.x, d.y], rooms); d.room = r ? r.id : null; return d; }
  if (d.kind === "light") { const r = roomAt([d.x, d.y], rooms); d.room = r ? r.id : null; d.shared = (d.shared || []).filter(id => fp.rooms.some(x => x.id === id) && id !== d.room); }
  else if (d.covers_auto !== false) d.covers = coveredRooms(d, rooms, pairsByFloor && pairsByFloor[d.floor]);
  return d;
}
export function settleAll(fp) {
  const pairs = {};   // open-plan pairs once per floor, not once per device
  for (const f of fp.floors) pairs[f.id] = openPlanPairs(fp.rooms.filter(r => r.floor === f.id));
  for (const d of fp.devices) settleDevice(fp, d, pairs);
  return fp;
}

// take a corner out of a room (a room keeps at least three). Returns false when it can't.
export function removeCorner(edit, fp, roomId, i, notice) {
  const room = fp.rooms.find(r => r.id === roomId);
  if (!room || i == null || i >= room.points.length) return false;
  if (room.points.length <= 3) { notice("A room needs at least three corners. Delete the room instead, if it isn't wanted."); return false; }
  edit(p => { const r = p.rooms.find(x => x.id === roomId); r.points.splice(i, 1); settleAll(p); });
  return true;
}

const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

export function Plan({ fp, floorId, devices, live, sel, setSel, tool, setTool, edit, begin, preview, end, snap, image, onNotice, fitRooms, onMeasure, onSplit, idlePulse = false, show = { lights: true, sensors: true, names: true, doors: true, av: true, control: true }, onTap, iconScale = 1 }) {
  const wrap = useRef(null), svg = useRef(null);
  const [size, setSize] = useState({ w: 800, h: 560 });
  const [view, setView] = useState(null);
  const [draft, setDraft] = useState(null);     // room being drawn: { kind: rect|poly, pts, cur }
  const [hover, setHover] = useState(null);     // pointer position (m), for the poly preview and the readout
  const drag = useRef(null);
  const lastCorner = useRef(null);
  const floor = fp.floors.find(f => f.id === floorId) || fp.floors[0];
  const rooms = fp.rooms.filter(r => r.floor === floor.id);
  const openings = fp.openings.filter(o => o.floor === floor.id);
  const open = React.useMemo(() => openPlanPairs(rooms), [JSON.stringify(rooms.map(r => r.points))]);
  const groups = React.useMemo(() => openPlanGroups(rooms, open), [open]);
  // the open-plan space a device is in, as an svg clip: what it lights or sees ends at the walls (null: not in a room)
  const spaceClip = (id, d, extra) => {
    const sp = spaceAt(d.kind === "sensor" ? sensorPoint(d, rooms) : [d.x, d.y], rooms, open, groups);
    if (!sp) return null;
    const list = [...sp.rooms, ...rooms.filter(r => (extra || []).includes(r.id) && !sp.ids.has(r.id))];
    return <clipPath id={id}>{list.map(r => <polygon key={r.id} points={r.points.map(p => p.join(",")).join(" ")} />)}</clipPath>;
  };
  const placed = fp.devices.filter(d => d.floor === floor.id);
  const g = fp.grid || 0.25;
  const sn = v => (snap ? round(snapTo(v, g)) : round(v));

  useLayoutEffect(() => {
    const el = wrap.current;
    const ro = new ResizeObserver(() => setSize({ w: Math.max(200, el.clientWidth), h: Math.max(200, el.clientHeight) }));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  // fit the floor when it changes (or on first show)
  // the whole floor, or (fitRooms, the read-only view) just the rooms drawn on it
  const fit = () => {
    let x0 = 0, y0 = 0, x1 = floor.w, y1 = floor.h;
    const pts = fitRooms ? fp.rooms.filter(r => r.floor === floor.id).flatMap(r => r.points) : [];
    if (pts.length) { x0 = Math.min(...pts.map(p => p[0])) - 0.5; x1 = Math.max(...pts.map(p => p[0])) + 0.5; y0 = Math.min(...pts.map(p => p[1])) - 0.5; y1 = Math.max(...pts.map(p => p[1])) + 0.5; }
    const z = clamp(Math.min((size.w - 40) / (x1 - x0), (size.h - 40) / (y1 - y0)), 6, 300);
    setView({ x: (x0 + x1) / 2 - size.w / 2 / z, y: (y0 + y1) / 2 - size.h / 2 / z, z });
  };
  const moved = useRef(false);
  useEffect(() => { moved.current = false; fit(); }, [floor.id]);
  useEffect(() => { if (!moved.current) fit(); }, [size.w, size.h]);
  useEffect(() => { const f = () => { moved.current = false; fit(); }; window.addEventListener("io-fit", f); return () => window.removeEventListener("io-fit", f); });
  useEffect(() => { setDraft(null); }, [tool, floor.id]);

  const v = view || { x: 0, y: 0, z: 40 };
  const px = 1 / v.z;   // one screen pixel in metres
  const toWorld = e => {
    const r = svg.current.getBoundingClientRect();
    return [v.x + (e.clientX - r.left) / v.z, v.y + (e.clientY - r.top) / v.z];
  };
  const zoomAt = (factor, cx, cy) => { moved.current = true; setView(o => {
    const z = clamp(o.z * factor, 6, 300);
    const r = svg.current.getBoundingClientRect();
    const mx = o.x + (cx - r.left) / o.z, my = o.y + (cy - r.top) / o.z;
    return { x: mx - (cx - r.left) / z, y: my - (cy - r.top) / z, z };
  }); };
  useEffect(() => {
    const el = svg.current;
    const onWheel = e => { e.preventDefault(); zoomAt(Math.exp(-e.deltaY * 0.0015), e.clientX, e.clientY); };
    el.addEventListener("wheel", onWheel, { passive: false });
    const onZoom = e => { const r = el.getBoundingClientRect(); zoomAt(e.detail, r.left + r.width / 2, r.top + r.height / 2); };
    window.addEventListener("io-zoom", onZoom);
    return () => { el.removeEventListener("wheel", onWheel); window.removeEventListener("io-zoom", onZoom); };
  }, []);

  // ---- editing helpers ----
  function nextRoomName() { let n = fp.rooms.length + 1; while (fp.rooms.some(r => r.name === `Room ${n}`)) n++; return `Room ${n}`; }
  function addRoom(pts) {
    const id = newId("r");
    edit(p => {
      p.rooms.push({ id, floor: floor.id, name: nextRoomName(), type: "other", color: ROOM_COLORS[p.rooms.length % ROOM_COLORS.length], points: pts, manual_only: false, island_ok: false });
      settleAll(p);
    });
    setSel({ kind: "room", id });
  }
  function addOpening(pt) {
    const near = roomsNear(pt, rooms, Math.max(0.35, 10 * px));
    if (near.length === 0) { onNotice("Click on a wall between two rooms to add a door or archway."); return; }
    const id = newId("o");
    const a = near[0], b = near.find(x => x.room.id !== a.room.id);
    const at = a.wall.point;
    edit(p => { p.openings.push({ id, type: b ? "door" : "stairs", floor: floor.id, x: round(at[0]), y: round(at[1]), rooms: [a.room.id, b ? b.room.id : ""] }); });
    setSel({ kind: "opening", id });
    if (!b) onNotice("Only one room here, so this is stairs. Choose the room they lead to on the right.");
  }
  function placeDevice(key, pt) {
    const d = devices[key];
    if (!d) return;
    edit(p => {
      p.devices = p.devices.filter(x => devKey(x) !== key);
      const x = d.kind === "light"
        ? { id: d.id, kind: "light", floor: floor.id, x: round(pt[0]), y: round(pt[1]), light_type: "dimmer", shared: [] }
        : d.kind === "contact" ? { id: d.id, kind: "contact", floor: floor.id, x: round(pt[0]), y: round(pt[1]), opening: null, opening_auto: true, invert: false }
        : d.kind === "fan" ? { id: d.id, kind: "fan", floor: floor.id, x: round(pt[0]), y: round(pt[1]), invert: false }
        : { id: d.id, kind: "sensor", floor: floor.id, x: round(pt[0]), y: round(pt[1]), radius: 4, cone: 360, dir: 0, covers: [], covers_auto: true, invert: false, hold: null };
      p.devices.push(settleDevice(p, x));
    });
    setSel({ kind: "device", id: key });
    setTool("select");
  }

  // ---- pointer input ----
  function down(e, target) {
    if (e.button === 2) return;
    const pt = toWorld(e);
    svg.current.setPointerCapture(e.pointerId);
    if (tool === "pan" || e.button === 1 || (target.kind === "bg" && tool === "select")) {
      if (target.kind === "bg" && tool === "select") setSel(null);
      // the locked view (onTap): a tap on a light or a room's TV and speaker, not a drag, is passed on
      drag.current = { kind: "pan", sx: e.clientX, sy: e.clientY, v0: v, tap: onTap && (target.kind === "device" || target.kind === "av" || target.kind === "ctl") ? target : null };
      return;
    }
    if (tool === "rect") { const s = [sn(pt[0]), sn(pt[1])]; setDraft({ kind: "rect", pts: [s], cur: s }); drag.current = { kind: "rect" }; return; }
    if (tool === "poly") {
      const s = [sn(pt[0]), sn(pt[1])];
      // (worked out here, not in a setDraft updater: React may run an updater twice, which made two rooms)
      const pts = draft && draft.kind === "poly" ? draft.pts : [];
      if (pts.length >= 3 && Math.hypot(pts[0][0] - s[0], pts[0][1] - s[1]) < Math.max(g * 0.6, 8 * px)) { setDraft(null); addRoom(pts); setTool("select"); return; }
      if (pts.length && pts[pts.length - 1][0] === s[0] && pts[pts.length - 1][1] === s[1]) return;
      setDraft({ kind: "poly", pts: [...pts, s], cur: s });
      return;
    }
    if (tool === "opening") { addOpening(pt); setTool("select"); return; }
    if (typeof tool === "object" && tool.split) {
      const q = [sn(pt[0]), sn(pt[1])];
      if (draft && draft.kind === "split") { const a = draft.pts[0]; setDraft(null); setTool("select"); onSplit(tool.split, a, q); return; }
      setDraft({ kind: "split", pts: [q], cur: q });
      return;
    }
    if (tool === "measure") {
      if (draft && draft.kind === "measure") { const a = draft.pts[0]; setDraft(null); setTool("select"); if (Math.hypot(pt[0] - a[0], pt[1] - a[1]) > 0.05) onMeasure(a, pt); return; }
      setDraft({ kind: "measure", pts: [pt], cur: pt });
      drag.current = { kind: "measure", sx: e.clientX, sy: e.clientY };   // a drag to the other end works too
      return;
    }
    if (typeof tool === "object" && tool.place) { placeDevice(tool.place, [sn(pt[0]), sn(pt[1])]); return; }
    // select tool on something
    if (target.kind === "vertex") {
      const again = lastCorner.current && lastCorner.current.room === target.room && lastCorner.current.i === target.i && Date.now() - lastCorner.current.t < 450;
      lastCorner.current = { room: target.room, i: target.i, t: Date.now() };
      // a double-click on a corner removes it (handled here: the plan holds the pointer while a corner is pressed)
      if (again) { lastCorner.current = null; if (removeCorner(edit, fp, target.room, target.i, onNotice)) setSel({ kind: "room", id: target.room }); return; }
      if (e.shiftKey || e.altKey) { if (removeCorner(edit, fp, target.room, target.i, onNotice)) setSel({ kind: "room", id: target.room }); return; }
      setSel({ kind: "room", id: target.room, corner: target.i });   // selected: Delete or Remove corner takes it out
      begin(); drag.current = { kind: "vertex", room: target.room, i: target.i };
      return;
    }
    if (target.kind === "mid") {
      begin();
      const s = [sn(pt[0]), sn(pt[1])];
      preview(p => { p.rooms.find(x => x.id === target.room).points.splice(target.i + 1, 0, s); });
      setSel({ kind: "room", id: target.room, corner: target.i + 1 });
      drag.current = { kind: "vertex", room: target.room, i: target.i + 1 };
      return;
    }
    if (target.kind === "radius" || target.kind === "dir") { begin(); drag.current = { kind: target.kind, key: target.key }; return; }
    // a selected room's name (with its control state) or AV icons, moved by hand where they overlap something
    if (target.kind === "mark") { begin(); drag.current = { kind: "mark", room: target.room, which: target.which, at0: target.at, start: pt }; return; }
    setSel({ kind: target.kind, id: target.id });
    begin();
    drag.current = { kind: "move", what: target.kind, id: target.id, start: pt, moved: false, orig: JSON.parse(JSON.stringify(fp)) };
  }
  function move(e) {
    const pt = toWorld(e);
    setHover(pt);
    const d = drag.current;
    if (!d) {
      if (draft && draft.kind === "poly") setDraft({ ...draft, cur: [sn(pt[0]), sn(pt[1])] });
      if (draft && draft.kind === "measure") setDraft({ ...draft, cur: pt });
      if (draft && draft.kind === "split") setDraft({ ...draft, cur: [sn(pt[0]), sn(pt[1])] });
      return;
    }
    if (d.kind === "pan") { moved.current = true; setView({ ...d.v0, x: d.v0.x - (e.clientX - d.sx) / d.v0.z, y: d.v0.y - (e.clientY - d.sy) / d.v0.z }); return; }
    if (d.kind === "rect") { setDraft(x => x && { ...x, cur: [sn(pt[0]), sn(pt[1])] }); return; }
    if (d.kind === "measure") { setDraft(x => x && { ...x, cur: pt }); return; }
    if (d.kind === "vertex") { preview(p => { p.rooms.find(x => x.id === d.room).points[d.i] = [sn(pt[0]), sn(pt[1])]; }); return; }
    if (d.kind === "radius") { preview(p => { const s = p.devices.find(x => devKey(x) === d.key); s.radius = round(clamp(Math.hypot(pt[0] - s.x, pt[1] - s.y), 0.5, 30)); settleDevice(p, s); }); return; }
    if (d.kind === "dir") { preview(p => { const s = p.devices.find(x => devKey(x) === d.key); s.dir = Math.round(((Math.atan2(pt[1] - s.y, pt[0] - s.x) * 180) / Math.PI + 360) % 360); settleDevice(p, s); }); return; }
    if (d.kind === "mark") {
      const dx = pt[0] - d.start[0], dy = pt[1] - d.start[1];
      preview(p => { const r = p.rooms.find(x => x.id === d.room); r.marks = { ...(r.marks || {}), [d.which]: [round(d.at0[0] + dx), round(d.at0[1] + dy)] }; });
      return;
    }
    if (d.kind === "move") {
      let dx = pt[0] - d.start[0], dy = pt[1] - d.start[1];
      if (!d.moved && Math.hypot(dx, dy) < 4 * px) return;
      d.moved = true;
      if (snap && d.what === "room") { dx = snapTo(dx, g); dy = snapTo(dy, g); }
      preview(p => {
        const o = d.orig;
        if (d.what === "room") {
          const r = p.rooms.find(x => x.id === d.id), r0 = o.rooms.find(x => x.id === d.id);
          r.points = r0.points.map(([x, y]) => [round(x + dx), round(y + dy)]);
          // its name and icons, where they were moved by hand, go with it
          if (r0.marks) { r.marks = {}; for (const k of Object.keys(r0.marks)) if (r0.marks[k]) r.marks[k] = [round(r0.marks[k][0] + dx), round(r0.marks[k][1] + dy)]; }
          // lights and sensors inside it move with it
          const inside = o.devices.filter(x => x.floor === r0.floor && inPolygon([x.x, x.y], r0.points)).map(devKey);
          for (const x of p.devices) if (inside.includes(devKey(x))) { const x0 = o.devices.find(y => devKey(y) === devKey(x)); x.x = round(x0.x + dx); x.y = round(x0.y + dy); }
          settleAll(p);
        } else if (d.what === "device") {
          const x = p.devices.find(y => devKey(y) === d.id), x0 = o.devices.find(y => devKey(y) === d.id);
          x.x = sn(x0.x + dx); x.y = sn(x0.y + dy); settleDevice(p, x);
        } else if (d.what === "opening") {
          const x = p.openings.find(y => y.id === d.id);
          const r = p.rooms.find(y => y.id === x.rooms[0]);
          const w = r ? nearestWall([pt[0], pt[1]], r.points) : null;
          const q = w && w.dist < 1 ? w.point : pt;
          x.x = round(q[0]); x.y = round(q[1]);
        }
      });
    }
  }
  function up(e) {
    const d = drag.current;
    drag.current = null;
    try { svg.current.releasePointerCapture(e.pointerId); } catch (x) {}
    if (!d) return;
    if (d.kind === "pan" && d.tap && Math.hypot(e.clientX - d.sx, e.clientY - d.sy) < 8) { onTap(d.tap); return; }
    if (d.kind === "rect") {
      const dr = draft; setDraft(null);
      if (!dr) return;
      const [a, b] = [dr.pts[0], dr.cur];
      const x0 = Math.min(a[0], b[0]), x1 = Math.max(a[0], b[0]), y0 = Math.min(a[1], b[1]), y1 = Math.max(a[1], b[1]);
      if (x1 - x0 < Math.max(g, 0.3) || y1 - y0 < Math.max(g, 0.3)) { onNotice("Drag across the floor to draw a room."); return; }
      addRoom([[x0, y0], [x1, y0], [x1, y1], [x0, y1]]);
      setTool("select");
      return;
    }
    if (d.kind === "measure") {
      // let go after a drag: that's the other end; a plain click waits for the second click
      if (Math.hypot(e.clientX - d.sx, e.clientY - d.sy) > 8) {
        const pt = toWorld(e), dr = draft;
        setDraft(null); setTool("select");
        if (dr && Math.hypot(pt[0] - dr.pts[0][0], pt[1] - dr.pts[0][1]) > 0.05) onMeasure(dr.pts[0], pt);
      }
      return;
    }
    if (["vertex", "radius", "dir", "move", "mark"].includes(d.kind)) end();
  }
  function dbl(e) { if (tool === "poly" && draft && draft.pts.length >= 3) { const pts = draft.pts; setDraft(null); addRoom(pts); setTool("select"); } }
  useEffect(() => {
    const k = e => {
      if (e.target && /input|textarea|select/i.test(e.target.tagName)) return;
      if (e.key === "Escape") { setDraft(null); setTool("select"); }
      if (e.key === "Enter" && draft && draft.kind === "poly" && draft.pts.length >= 3) { const pts = draft.pts; setDraft(null); addRoom(pts); setTool("select"); }
    };
    window.addEventListener("keydown", k);
    return () => window.removeEventListener("keydown", k);
  });

  // ---- drawing ----
  const vb = `${v.x} ${v.y} ${size.w / v.z} ${size.h / v.z}`;
  const fs = 12 * px;
  const isSel = (kind, id) => sel && sel.kind === kind && sel.id === id;
  const selRoom = sel && sel.kind === "room" ? fp.rooms.find(r => r.id === sel.id && r.floor === floor.id) : null;
  const cursor = tool === "pan" ? "grab" : tool === "select" ? "default" : "crosshair";
  const showLabels = v.z >= 22;
  const lightMode = showMode(show.lights), sensorMode = showMode(show.sensors);
  // a device's name: with the device (when zoomed in enough, or selected), never (device only, unless selected),
  // or in its place (name only); y: below the device, or on it
  const labelOn = (mode, selected) => mode === "name" || selected || (mode === "both" && showLabels);
  // icons and their names drawn at iconScale (the floorplan button's Icon size); room outlines and names aren't
  const ip = px * iconScale, fsi = fs * iconScale;
  const labelY = (mode, d, below) => (mode === "name" ? d.y + fsi * 0.3 : d.y + below * ip);

  return <div ref={wrap} className="plan-wrap" onContextMenu={e => e.preventDefault()}>
    <svg ref={svg} className="plan" viewBox={vb} width={size.w} height={size.h} style={{ cursor }}
      onPointerMove={move} onPointerUp={up} onPointerCancel={up} onDoubleClick={dbl}
      onPointerDown={e => { if (e.target === svg.current || e.target.dataset.bg) down(e, { kind: "bg" }); }}
      onDragOver={e => e.preventDefault()}
      onDrop={e => { e.preventDefault(); const key = e.dataTransfer.getData("text/x-io-device"); if (key) { const pt = toWorld(e); placeDevice(key, [sn(pt[0]), sn(pt[1])]); } }}
      role="application" aria-label={`Floorplan of ${floor.name}`}>
      <defs>
        <pattern id="grid-minor" width={g} height={g} patternUnits="userSpaceOnUse">
          <path d={`M${g} 0H0V${g}`} fill="none" className="grid-minor" strokeWidth={px} />
        </pattern>
        <pattern id="grid-major" width="1" height="1" patternUnits="userSpaceOnUse">
          <rect width="1" height="1" fill={g < 1 && v.z * g >= 8 ? "url(#grid-minor)" : "none"} />
          <path d="M1 0H0V1" fill="none" className="grid-major" strokeWidth={px} />
        </pattern>
        {/* rooms where automatic control is off: hatched */}
        <pattern id="ctl-hatch" width={10 * px} height={10 * px} patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
          <line x1="0" y1="0" x2="0" y2={10 * px} className="ctl-hatch-line" strokeWidth={3 * px} />
        </pattern>
        <pattern id="ctl-hatch-home" width={10 * px} height={10 * px} patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
          <line x1="0" y1="0" x2="0" y2={10 * px} className="ctl-hatch-line home" strokeWidth={3 * px} />
        </pattern>
        <radialGradient id="glow"><stop offset="0" stopColor="var(--lamp)" stopOpacity="0.75" /><stop offset="1" stopColor="var(--lamp)" stopOpacity="0" /></radialGradient>
      </defs>
      <rect data-bg="1" x={v.x} y={v.y} width={size.w / v.z} height={size.h / v.z} fill="transparent" />
      {image && floor.image && floor.image.on && <image href={image} x={floor.image.x} y={floor.image.y} width={floor.image.w} height={floor.image.h}
        opacity={floor.image.opacity} preserveAspectRatio="none" style={{ pointerEvents: "none" }} />}
      <rect data-bg="1" x="0" y="0" width={floor.w} height={floor.h} fill="url(#grid-major)" className="floor-edge" strokeWidth={1.5 * px} />

      {rooms.map(r => {
        const selected = isSel("room", r.id);
        return <g key={r.id} className={"room" + (selected ? " sel" : "")}>
          <polygon points={r.points.map(p => p.join(",")).join(" ")} fill={r.color} fillOpacity={selected ? 0.3 : 0.18} stroke={r.color}
            strokeWidth={(selected ? 3 : 2) * px} strokeLinejoin="round" onPointerDown={e => { e.stopPropagation(); down(e, { kind: "room", id: r.id }); }} />
          {(() => {
            // automatic control off: hatched (its state also shows on the name)
            const ctl = show.control !== false ? live[`ctl:${r.id}`] : null;
            if (!ctl || ctl.on) return null;
            return <polygon points={r.points.map(p => p.join(",")).join(" ")} fill={`url(#${ctl.why === "home" ? "ctl-hatch-home" : "ctl-hatch"})`} style={{ pointerEvents: "none" }} />;
          })()}
        </g>;
      })}

      {/* open plan: where two rooms' edges meet there is no wall, drawn as a dotted line */}
      {show.doors !== false && open.map(x => x.edges.map((e, i) => <line key={x.a + x.b + i} x1={e[0][0]} y1={e[0][1]} x2={e[1][0]} y2={e[1][1]} className="openplan"
        strokeWidth={3 * ip} strokeDasharray={`${1 * ip} ${6 * ip}`} strokeLinecap="round"><title>Open plan: no wall between these rooms</title></line>))}
      {show.doors !== false && openings.map(o => {
        const r = fp.rooms.find(x => x.id === o.rooms[0]);
        const w = r ? nearestWall([o.x, o.y], r.points) : { angle: 0 };
        const deg = (w.angle * 180) / Math.PI;
        const len = openingWidth(o);
        const incomplete = !o.rooms[1];
        // drawn along the wall: local x runs along it, local y across it. The door swings into the first room
        // (Flip swing turns it the other way) from its hinge end (Swap hinge moves it to the other jamb).
        const nx = -Math.sin(w.angle), ny = Math.cos(w.angle);
        const into = r && inPolygon([o.x + nx * 0.3, o.y + ny * 0.3], r.points) ? 1 : -1;
        const side = into * (o.swing === -1 ? -1 : 1), hinge = o.hinge === -1 ? 1 : -1;
        const t = Math.max(0.11, 7 * ip);          // how far the jambs reach either side of the wall line
        const hx = hinge * len / 2, fx = -hinge * len / 2;
        const bold = 3.4 * ip, thin = 2 * ip;
        return <g key={o.id} className={"opening " + o.type + (isSel("opening", o.id) ? " sel" : "") + (incomplete ? " incomplete" : "")}
          transform={`translate(${o.x} ${o.y}) rotate(${deg})`} onPointerDown={e => { e.stopPropagation(); down(e, { kind: "opening", id: o.id }); }}>
          <title>{o.type === "stairs" ? "Stairs" : o.type === "arch" ? "Archway" : o.type === "sliding" ? "Sliding door" : o.type === "garage" ? "Garage door" : "Door"}</title>
          {/* the gap in the wall (paper colour over the room edges), and a wider invisible area to click */}
          <rect className="gap" x={-len / 2} y={-3 * ip} width={len} height={6 * ip} strokeWidth={0} />
          <rect className="hit" x={-len / 2 - 0.1} y={o.type === "door" ? Math.min(-t, side * len) - 0.05 : -0.25} width={len + 0.2} height={o.type === "door" ? len + t + 0.1 : 0.5} />
          {o.type !== "stairs" && <g className="jambs" strokeWidth={bold} strokeLinecap="square">
            <line x1={-len / 2} x2={-len / 2} y1={-t} y2={t} /><line x1={len / 2} x2={len / 2} y1={-t} y2={t} />
          </g>}
          {o.type === "door" && <>
            <line className="leaf" x1={hx} y1={0} x2={hx} y2={side * len} strokeWidth={bold} strokeLinecap="round" />
            <path className="swing" d={`M${hx} ${side * len}A${len} ${len} 0 0 ${(hinge > 0) === (side > 0) ? 1 : 0} ${fx} 0`} fill="none" strokeWidth={thin} />
          </>}
          {o.type === "sliding" && (() => {
            // two panels in the wall, one each side of its line, overlapping in the middle; the moving one (Swap side
            // picks it) has an arrow the way it slides open, over the fixed one
            const h = hinge, pt = Math.max(0.035, 2.5 * ip), th = Math.max(0.04, 3 * ip), lap = Math.min(0.1, len * 0.08);
            const fixed = [Math.min(h * len / 2, -h * lap), Math.max(h * len / 2, -h * lap)];
            const moving = [Math.min(-h * len / 2, h * lap), Math.max(-h * len / 2, h * lap)];
            const ay = side * (pt + th + Math.max(0.08, 6 * ip)), a0 = -h * len * 0.32, a1 = h * len * 0.02;
            return <g className="slide">
              <rect className="panel" x={fixed[0]} y={-side * (pt + th)} width={fixed[1] - fixed[0]} height={th} strokeWidth={thin} />
              <rect className="panel moving" x={moving[0]} y={side * pt} width={moving[1] - moving[0]} height={th} strokeWidth={thin} />
              <path className="swing" d={`M${a0} ${ay}H${a1}m${-h * Math.max(0.08, 6 * ip)} ${-Math.max(0.05, 4 * ip)}l${h * Math.max(0.08, 6 * ip)} ${Math.max(0.05, 4 * ip)}l${-h * Math.max(0.08, 6 * ip)} ${Math.max(0.05, 4 * ip)}`} fill="none" strokeWidth={thin} strokeLinecap="round" strokeLinejoin="round" />
            </g>;
          })()}
          {o.type === "garage" && (() => {
            // the door panel closed in the wall, and dashed where it runs overhead into the room when open
            const th = Math.max(0.05, 4 * ip), deep = Math.min(2.1, len * 0.75);
            return <g className="garage">
              <rect className="panel" x={-len / 2} y={-th / 2} width={len} height={th} strokeWidth={thin} />
              <path className="swing" d={`M${-len / 2} 0V${side * deep}H${len / 2}V0`} fill="none" strokeWidth={thin} strokeDasharray={`${6 * ip} ${4 * ip}`} />
              {[1, 2, 3].map(i => <line key={i} className="swing" x1={-len / 2} x2={len / 2} y1={side * deep * i / 4} y2={side * deep * i / 4} strokeWidth={thin * 0.6} strokeDasharray={`${2 * ip} ${4 * ip}`} />)}
            </g>;
          })()}
          {o.type === "arch" && <g className="jambs" strokeWidth={thin} strokeDasharray={`${6 * ip} ${4 * ip}`}>
            <line x1={-len / 2} x2={len / 2} y1={-t} y2={-t} /><line x1={-len / 2} x2={len / 2} y1={t} y2={t} /></g>}
          {o.type === "stairs" && <g className="treads" strokeWidth={thin}>
            <rect x={-len / 2} y={-0.22} width={len} height={0.44} rx={2 * ip} strokeWidth={bold} />
            {[1, 2, 3, 4, 5].map(i => <line key={i} x1={-len / 2 + (len * i) / 6} x2={-len / 2 + (len * i) / 6} y1={-0.22} y2={0.22} />)}
            <path d={`M${-len / 2 + 0.12} 0H${len / 2 - 0.16}m-0.1 -0.07l0.1 0.07l-0.1 0.07`} fill="none" strokeWidth={thin} />
          </g>}
        </g>;
      })}

      {sensorMode && placed.filter(d => d.kind === "sensor").map(d => {
        const key = devKey(d), l = live[d.id] || {}, known = devices[key];
        const selected = isSel("device", key);
        const space = spaceClip(`sp-${d.id}`, d);
        // automatic control off in every room it covers (or in its own room): drawn light grey, with no fill and no pulse
        const rs = (d.covers && d.covers.length) ? d.covers : [((spaceAt(sensorPoint(d, rooms), rooms, open, groups) || {}).home)].filter(Boolean);
        const off = rs.length > 0 && rs.every(id => live[`ctl:${id}`] && live[`ctl:${id}`].on === false);
        return <g key={key} className={"sensor" + (l.motion && !off ? " motion" : "") + (selected ? " sel" : "") + (known ? "" : " missing") + (sensorMode === "name" ? " name-only" : "") + (off ? " ctl-off" : "")}>
          {space}
          {/* what it sees stops at the walls of its space (its room and the rooms open plan to it); with its name
              only, its range isn't drawn unless it's selected */}
          {(sensorMode !== "name" || selected) && <g clipPath={space ? `url(#sp-${d.id})` : undefined}>
            <path d={coveragePath(d)} className="coverage" strokeWidth={1.2 * ip} strokeDasharray={`${4 * ip} ${3 * ip}`} />
            {/* the pulse spreads out from the sensor, only inside what it sees (a cone for a narrow sensor) */}
            {(l.motion || idlePulse) && !off && <>
              <clipPath id={`cov-${d.id}`}><path d={coveragePath(d)} /></clipPath>
              <g clipPath={`url(#cov-${d.id})`}><circle key={l.motion ? "on" : "idle"} cx={d.x} cy={d.y} r={d.radius} className={"pulse" + (l.motion ? "" : " idle")} strokeWidth={(l.motion ? 2 : 1.5) * ip} /></g>
            </>}
          </g>}
          <g onPointerDown={e => { e.stopPropagation(); down(e, { kind: "device", id: key }); }}>
            <rect x={d.x - 8 * ip} y={d.y - 8 * ip} width={16 * ip} height={16 * ip} rx={4 * ip} className="sensor-icon" strokeWidth={(selected ? 3 : 1.5) * ip} strokeDasharray={known ? undefined : `${3 * ip} ${2 * ip}`} />
            <path d={`M${d.x - 3 * ip} ${d.y + 2 * ip}a${4 * ip} ${4 * ip} 0 0 1 ${6 * ip} 0M${d.x - 5 * ip} ${d.y - 1 * ip}a${7 * ip} ${7 * ip} 0 0 1 ${10 * ip} 0`} className="sensor-waves" strokeWidth={1.4 * ip} fill="none" />
            <title>{(known && known.name) || `Sensor ${d.id}`}{l.motion ? " (motion)" : ""}</title>
          </g>
          {labelOn(sensorMode, selected) && <text x={d.x} y={labelY(sensorMode, d, 18)} fontSize={fsi * 0.85} className="dev-label" strokeWidth={3 * ip} textAnchor="middle" style={{ pointerEvents: "none" }}>{(known && known.name) || `Sensor ${d.id}`}</text>}
          {selected && <>
            <circle cx={d.x + d.radius * Math.cos(((d.dir || 0) + ((d.cone ?? 360) >= 360 ? 0 : d.cone / 2)) * Math.PI / 180)} cy={d.y + d.radius * Math.sin(((d.dir || 0) + ((d.cone ?? 360) >= 360 ? 0 : d.cone / 2)) * Math.PI / 180)}
              r={6 * ip} className="handle" strokeWidth={1.5 * ip} onPointerDown={e => { e.stopPropagation(); down(e, { kind: "radius", key }); }}><title>Drag to change how far it sees</title></circle>
            {(d.cone ?? 360) < 360 && <circle cx={d.x + d.radius * 0.6 * Math.cos((d.dir || 0) * Math.PI / 180)} cy={d.y + d.radius * 0.6 * Math.sin((d.dir || 0) * Math.PI / 180)}
              r={6 * ip} className="handle dir" strokeWidth={1.5 * ip} onPointerDown={e => { e.stopPropagation(); down(e, { kind: "dir", key }); }}><title>Drag to turn it</title></circle>}
          </>}
        </g>;
      })}

      {sensorMode && placed.filter(d => d.kind === "contact").map(d => {
        const key = devKey(d), l = live[d.id] || {}, known = devices[key];
        const selected = isSel("device", key);
        const o = d.opening && fp.openings.find(x => x.id === d.opening);
        const name = (known && known.name) || `Contact ${d.id}`;
        return <g key={key} className={"contact" + (l.open ? " open" : "") + (selected ? " sel" : "") + (known ? "" : " missing") + (sensorMode === "name" ? " name-only" : "")}>
          {o && <line x1={d.x} y1={d.y} x2={o.x} y2={o.y} className="contact-link" strokeWidth={1.5 * ip} strokeDasharray={`${3 * ip} ${3 * ip}`} />}
          <g onPointerDown={e => { e.stopPropagation(); down(e, { kind: "device", id: key }); }}>
            <rect x={d.x - 7 * ip} y={d.y - 9 * ip} width={14 * ip} height={7 * ip} rx={2 * ip} className="contact-icon" strokeWidth={(selected ? 3 : 1.5) * ip} />
            <rect x={d.x - 7 * ip} y={d.y + (l.open ? 5 : 1) * ip} width={14 * ip} height={7 * ip} rx={2 * ip} className="contact-icon" strokeWidth={(selected ? 3 : 1.5) * ip} />
            <title>{name}{l.open ? " (open)" : l.seen ? " (closed)" : ""}</title>
          </g>
          {labelOn(sensorMode, selected) && <text x={d.x} y={labelY(sensorMode, d, 22)} fontSize={fsi * 0.85} className="dev-label" strokeWidth={3 * ip} textAnchor="middle" style={{ pointerEvents: "none" }}>{name}</text>}
        </g>;
      })}

      {lightMode && placed.filter(d => d.kind === "light").map(d => {
        const key = devKey(d), l = live[d.id] || {}, known = devices[key];
        const lvl = l.level || 0, selected = isSel("device", key);
        return <g key={key} className={"light" + (lvl > 0 ? " on" : "") + (selected ? " sel" : "") + (known ? "" : " missing") + (onTap ? " tappable" : "") + (lightMode === "name" ? " name-only" : "")}
          onPointerDown={e => { e.stopPropagation(); down(e, { kind: "device", id: key }); }}>
          {lvl > 0 && (() => {
            // the glow lights its own room and the rooms open plan to it (and rooms it's marked as lighting), not through walls
            const space = spaceClip(`lsp-${d.id}`, d, d.shared);
            return <>{space}<circle cx={d.x} cy={d.y} r={0.5 + 1.3 * (lvl / 100)} fill="url(#glow)" clipPath={space ? `url(#lsp-${d.id})` : undefined} style={{ pointerEvents: "none" }} /></>;
          })()}
          <circle cx={d.x} cy={d.y} r={8 * ip} className="bulb" strokeWidth={(selected ? 3 : 1.5) * ip} strokeDasharray={known ? undefined : `${3 * ip} ${2 * ip}`} style={{ fillOpacity: lvl > 0 ? 0.35 + 0.65 * lvl / 100 : 0 }} />
          {d.light_type === "switch" ? <rect x={d.x - 2.5 * ip} y={d.y - 2.5 * ip} width={5 * ip} height={5 * ip} className="bulb-core" />
            : <circle cx={d.x} cy={d.y} r={2.5 * ip} className="bulb-core" />}
          <title>{(known && known.name) || `Light ${d.id}`}{` (${lvl}%)`}</title>
          {labelOn(lightMode, selected) && <text x={d.x} y={labelY(lightMode, d, 18)} fontSize={fsi * 0.85} className="dev-label" strokeWidth={3 * ip} textAnchor="middle" style={{ pointerEvents: "none" }}>{(known && known.name) || `Light ${d.id}`}</text>}
        </g>;
      })}

      {/* extract fans: three blades in a ring, turning while it runs (shown with the lights) */}
      {lightMode && placed.filter(d => d.kind === "fan").map(d => {
        const key = devKey(d), l = live[d.id] || {}, known = devices[key], selected = isSel("device", key);
        const name = (known && known.name) || `Fan ${d.id}`;
        const blade = a => { const r = (a * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
          const p = (x, y) => `${d.x + (x * c - y * s) * ip} ${d.y + (x * s + y * c) * ip}`;
          return `M${p(0, 0)} C${p(2, -3)} ${p(6, -3)} ${p(6.5, 0)} C${p(5, 1)} ${p(2, 1.5)} ${p(0, 0)}Z`; };
        return <g key={key} className={"fan" + (l.on ? " on" : "") + (selected ? " sel" : "") + (known ? "" : " missing") + (lightMode === "name" ? " name-only" : "")}
          onPointerDown={e => { e.stopPropagation(); down(e, { kind: "device", id: key }); }}>
          <circle cx={d.x} cy={d.y} r={8 * ip} className="fan-ring" strokeWidth={(selected ? 3 : 1.5) * ip} strokeDasharray={known ? undefined : `${3 * ip} ${2 * ip}`} />
          <g className="fan-blades" style={{ transformOrigin: `${d.x}px ${d.y}px` }}>{[0, 120, 240].map(a => <path key={a} d={blade(a)} />)}</g>
          <title>{name}{l.seen ? (l.on ? " (running)" : " (off)") : ""}</title>
          {labelOn(lightMode, selected) && <text x={d.x} y={labelY(lightMode, d, 18)} fontSize={fsi * 0.85} className="dev-label" strokeWidth={3 * ip} textAnchor="middle" style={{ pointerEvents: "none" }}>{name}</text>}
        </g>;
      })}

      {/* room audio and video: a TV and / or speaker in the room's bottom-right corner, lit while the room's AV is on;
          drawn after the lights and sensors so they are always on top, each on a dark rounded tile with light grey lines.
          On: dark mode, a purple edge and glow with purple lines; light mode, a solid purple tile with white lines */}
      {show.av !== false && rooms.map(r => {
        const a = live[`av:${r.id}`];
        if (!a) return null;
        // what to draw: what the room has (both when that isn't known), plus anything playing
        const tv = a.tv || a.kind === "av" || a.kind === "video" || a.kind == null;
        const sp = a.speaker || a.kind === "av" || a.kind === "audio" || a.kind == null;
        if (!tv && !sp) return null;
        // a rounded tile for each icon (option C), a little larger than before
        const s = 10.5 * ip, half = s * 1.5, gap = 2 * half + 5 * ip, ic = s * 0.85;
        const xs = r.points.map(p => p[0]), ys = r.points.map(p => p[1]);
        let at = [Math.max(...xs) - half - 8 * ip, Math.max(...ys) - half - 8 * ip];   // clear of the corner
        if (!inPolygon(at, r.points) || !inPolygon([at[0] - gap * (tv && sp ? 1 : 0) - s, at[1]], r.points)) { const c = centroid(r.points); at = [c[0] + (tv && sp ? gap / 2 : 0), c[1] + 26 * ip]; }
        if (r.marks && r.marks.av) at = r.marks.av;   // moved by hand (where the speaker, the rightmost icon, sits)
        const movable = isSel("room", r.id) && tool === "select";
        const label = `${r.name}: audio and video ${a.on ? "on" : a.known ? "off" : "not known yet"}`;
        const tvAt = [at[0] - (sp ? gap : 0), at[1]];
        return <g key={"av" + r.id} className={"av" + (a.on ? " on" : "")} style={{ pointerEvents: "none" }}>
          <title>{label}</title>
          {onTap && <rect x={tvAt[0] - half - 4 * ip} y={at[1] - half - 4 * ip} width={at[0] - tvAt[0] + 2 * half + 8 * ip} height={2 * half + 8 * ip} fill="transparent"
            style={{ pointerEvents: "all", cursor: a.on ? "pointer" : "default" }} onPointerDown={e => { e.stopPropagation(); down(e, { kind: "av", room: r.id }); }} />}
          {movable && <rect x={tvAt[0] - half - 5 * ip} y={at[1] - half - 5 * ip} width={at[0] - tvAt[0] + 2 * half + 10 * ip} height={2 * half + 10 * ip} rx={8 * ip} className="mark-handle" strokeWidth={1.2 * ip} strokeDasharray={`${3 * ip} ${2 * ip}`}
            style={{ pointerEvents: "all", cursor: "move" }} onPointerDown={e => { e.stopPropagation(); down(e, { kind: "mark", room: r.id, which: "av", at }); }}><title>Drag to move the TV and speaker</title></rect>}
          {[tv && ["tv", tvAt, a.tv], sp && ["sp", at, a.speaker]].filter(Boolean).map(([k, [x, y], lit]) =>
            <g key={k} className={"av-icon" + (lit ? " lit" : "")}>
              {lit && <rect x={x - half - 4 * ip} y={y - half - 4 * ip} width={2 * half + 8 * ip} height={2 * half + 8 * ip} rx={9 * ip} className="av-glow" />}
              <rect x={x - half} y={y - half} width={2 * half} height={2 * half} rx={6 * ip} className="av-tile" strokeWidth={(lit ? 1.8 : 1.2) * ip} />
              <g className="av-line" strokeWidth={1.6 * ip} fill="none" strokeLinecap="round" strokeLinejoin="round">
                {k === "tv" ? <>
                  <rect x={x - ic} y={y - ic * 0.75} width={2 * ic} height={ic * 1.3} rx={1.6 * ip} />
                  <path d={`M${x - ic * 0.45} ${y + ic * 0.95}H${x + ic * 0.45}`} />
                </> : <>
                  <path d={`M${x - ic * 1.03} ${y - ic * 0.35}h${ic * 0.5}l${ic * 0.65} ${-ic * 0.55}v${ic * 1.8}l${-ic * 0.65} ${-ic * 0.55}h${-ic * 0.5}z`} />
                  <path d={`M${x + ic * 0.42} ${y - ic * 0.4}a${ic * 0.55} ${ic * 0.55} 0 0 1 0 ${ic * 0.8}M${x + ic * 0.72} ${y - ic * 0.8}a${ic} ${ic} 0 0 1 0 ${ic * 1.6}`} />
                </>}
              </g>
            </g>)}
        </g>;
      })}

      {/* room names (with their automatic control) on top of everything drawn in the rooms, so a light's glow
          never covers them (0.6.9) */}
      {rooms.map(r => {
        // the name sits in the room's top-left corner (a light is often in the middle); the middle if that corner is outside it
        const xs = r.points.map(p => p[0]), ys = r.points.map(p => p[1]);
        const corner = [Math.min(...xs) + 6 * px, Math.min(...ys) + 6 * px + fs];
        const topLeft = inPolygon(corner, r.points) && Math.max(...xs) - Math.min(...xs) > 50 * px;
        const selected = isSel("room", r.id);
        const own = r.marks && r.marks.name;   // moved by hand: centred on that point
        const c = own ? r.marks.name : topLeft ? corner : centroid(r.points);
        const anchor = own ? "middle" : topLeft ? "start" : "middle", base = own ? "middle" : topLeft ? "auto" : "middle";
        const nameAt = own ? r.marks.name : topLeft ? [corner[0] + (r.name.length * fs * 0.31), corner[1] - fs * 0.38] : c;   // its middle, for dragging
        const dragName = selected && tool === "select" && show.names !== false;
        return <g key={"name" + r.id} className="room-names">
          {dragName && (() => {
            // a box round the name to grab it by (the letters alone are hard to hit)
            const w = r.name.length * fs * 0.62 + 10 * px, h = fs * 1.5;
            const x0 = anchor === "start" ? c[0] - 5 * px : c[0] - w / 2, y0 = base === "auto" ? c[1] - fs * 1.15 : c[1] - h / 2;
            return <rect x={x0} y={y0} width={w} height={h} rx={4 * px} className="mark-handle" strokeWidth={1.2 * px} strokeDasharray={`${3 * px} ${2 * px}`}
              style={{ cursor: "move" }} onPointerDown={e => { e.stopPropagation(); down(e, { kind: "mark", room: r.id, which: "name", at: nameAt }); }}><title>Drag to move the name</title></rect>;
          })()}
          <RoomName r={r} c={c} corner={!own && topLeft} anchor={anchor} base={base} fs={fs} px={px} movable={dragName}
            names={show.names !== false} ctl={show.control !== false ? live[`ctl:${r.id}`] : null} mode={ctlMode(show.control)}
            onCtl={onTap ? e => { e.stopPropagation(); down(e, { kind: "ctl", room: r.id }); } : null} />
        </g>;
      })}

      {selRoom && tool === "select" && <g className="handles">
        {selRoom.points.map((p, i) => {
          const q = selRoom.points[(i + 1) % selRoom.points.length];
          return <g key={i}>
            <circle cx={(p[0] + q[0]) / 2} cy={(p[1] + q[1]) / 2} r={4 * px} className="handle mid" strokeWidth={1.2 * px}
              onPointerDown={e => { e.stopPropagation(); down(e, { kind: "mid", room: selRoom.id, i }); }}><title>Drag to add a corner</title></circle>
            <circle cx={p[0]} cy={p[1]} r={(sel.corner === i ? 7.5 : 6) * px} className={"handle" + (sel.corner === i ? " corner-sel" : "")} strokeWidth={1.5 * px}
              onPointerDown={e => { e.stopPropagation(); down(e, { kind: "vertex", room: selRoom.id, i }); }}>
              <title>Drag to move this corner. Double-click it, or select it and press Delete, to remove it</title></circle>
          </g>;
        })}
      </g>}

      {draft && draft.kind === "rect" && (() => {
        const [a, b] = [draft.pts[0], draft.cur];
        return <g><rect x={Math.min(a[0], b[0])} y={Math.min(a[1], b[1])} width={Math.abs(b[0] - a[0])} height={Math.abs(b[1] - a[1])} className="draft" strokeWidth={2 * px} />
          <text x={(a[0] + b[0]) / 2} y={(a[1] + b[1]) / 2} fontSize={fs} textAnchor="middle" dominantBaseline="middle" className="draft-label">
            {Math.abs(b[0] - a[0]).toFixed(2)} × {Math.abs(b[1] - a[1]).toFixed(2)} m</text></g>;
      })()}
      {draft && draft.kind === "measure" && <g className="measure">
        <line x1={draft.pts[0][0]} y1={draft.pts[0][1]} x2={draft.cur[0]} y2={draft.cur[1]} strokeWidth={2 * px} />
        <circle cx={draft.pts[0][0]} cy={draft.pts[0][1]} r={4 * px} />
        <text x={(draft.pts[0][0] + draft.cur[0]) / 2} y={(draft.pts[0][1] + draft.cur[1]) / 2 - 8 * px} fontSize={fs} textAnchor="middle" className="draft-label" strokeWidth={3 * px}>
          {Math.hypot(draft.cur[0] - draft.pts[0][0], draft.cur[1] - draft.pts[0][1]).toFixed(2)} m on the plan</text>
      </g>}
      {draft && draft.kind === "split" && <g className="measure">
        <line x1={draft.pts[0][0]} y1={draft.pts[0][1]} x2={draft.cur[0]} y2={draft.cur[1]} strokeWidth={2 * px} strokeDasharray={`${6 * px} ${4 * px}`} />
        <circle cx={draft.pts[0][0]} cy={draft.pts[0][1]} r={4 * px} />
      </g>}
      {draft && draft.kind === "poly" && <g>
        <polyline points={[...draft.pts, draft.cur].map(p => p.join(",")).join(" ")} className="draft" fill="none" strokeWidth={2 * px} />
        {draft.pts.map((p, i) => <circle key={i} cx={p[0]} cy={p[1]} r={(i === 0 ? 6 : 4) * px} className={"handle" + (i === 0 ? " first" : "")} strokeWidth={1.5 * px} />)}
      </g>}
    </svg>
    <div className="plan-readout num" aria-hidden="true">
      {hover ? `${hover[0].toFixed(2)}, ${hover[1].toFixed(2)} m` : ""}
      <span className="scale"><i style={{ width: v.z }} />1 m</span>
    </div>
    {tool === "poly" && <div className="plan-hint">Click each corner. Click the first corner, double-click or press Enter to finish. Esc cancels.</div>}
    {tool === "rect" && <div className="plan-hint">Drag across the floor to draw a rectangular room.</div>}
    {typeof tool === "object" && tool.split && <div className="plan-hint">Click on one wall, then on the opposite wall, where the room should be cut in two. Esc cancels.</div>}
    {tool === "measure" && <div className="plan-hint">Click both ends of a wall whose real length you know (or drag from one end to the other), such as an outside wall with a dimension on the drawing.</div>}
    {tool === "opening" && <div className="plan-hint">Click on the wall between two rooms. On a room's edge with no room beside it, it becomes stairs.</div>}
    {typeof tool === "object" && tool.place && <div className="plan-hint">Click where {(devices[tool.place] || {}).name || "the device"} is. Esc cancels.</div>}
  </div>;
}

// A room's name, with its automatic control on it (0.6.6; measured and centred 0.6.8):
//   mode "pill": the name centred in a pill (a translucent darkening when active; red or amber when off)
//   mode "caption": a dot a fixed gap before the name, and its state under the name
// The name's width is measured once drawn (letters differ in width), so the pill and the dot fit it exactly.
// corner: the name sits in the room's top-left corner (c is where its text started); otherwise it is centred on c.
function RoomName({ r, c, corner, anchor, base, fs, px, movable, names, ctl, mode, onCtl }) {
  const ref = useRef(null);
  const nfs = fs * 1.05;
  const [w, setW] = useState(() => r.name.length * nfs * 0.6);
  useLayoutEffect(() => {
    const measure = () => { try { const n = ref.current && ref.current.getComputedTextLength(); if (n > 0) setW(n); } catch (e) { /* not drawn yet */ } };
    measure();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(measure);
  }, [r.name, nfs, ctl ? mode : null, names]);
  const k = ctl ? (ctl.on ? "on" : ctl.why === "home" ? "home" : "off") : null;
  const label = ctl ? `${r.name}: automatic control ${ctl.on ? "active" : k === "home" ? "held off (the whole home is off)" : "disabled"}` : r.name;
  const sub = r.manual_only;
  if (!ctl || !names) {
    // the name alone as before (and with names hidden, the control as a dot where the name would be)
    return <g className={"room-name" + (k ? " ctl-" + k : "")}>
      {names && <text ref={ref} x={c[0]} y={c[1]} fontSize={nfs} className={"room-label" + (movable ? " movable" : "")} strokeWidth={3 * px} textAnchor={anchor} dominantBaseline={base}
        style={{ pointerEvents: "none" }}>{r.name}</text>}
      {names && sub && <text x={c[0]} y={c[1] + fs * 1.2} fontSize={fs * 0.85} className="room-sub" textAnchor={anchor} dominantBaseline={base} style={{ pointerEvents: "none" }}>manual only</text>}
      {ctl && <><title>{label}</title><circle cx={c[0]} cy={c[1]} r={nfs * 0.32} className="ctl-dot" style={{ pointerEvents: "none" }} />
        {onCtl && <circle cx={c[0]} cy={c[1]} r={nfs} className="tap" fill="transparent" style={{ pointerEvents: "all", cursor: "pointer" }} onPointerDown={onCtl}><title>{label}</title></circle>}</>}
    </g>;
  }
  // the block: its size, then its top-left (in the corner: just inside the walls; otherwise centred on c)
  const pill = mode === "pill";
  const padX = nfs * 0.62, h = nfs * 1.55;          // pill
  const dotR = nfs * 0.28, gap = nfs * 0.4;          // caption: the dot, and the same gap from it to the name every time
  const capFs = fs * 0.85, capH = capFs * 1.25;
  const bw = pill ? w + 2 * padX : dotR * 2 + gap + w;
  const row = pill ? h : nfs * 1.2;                 // the name's row
  const bh = row + (pill ? 0 : capH);
  const x0 = corner ? c[0] - 2 * px : c[0] - bw / 2;
  const y0 = corner ? c[1] - fs * 1.05 : c[1] - row / 2;
  const rowY = y0 + row / 2;                          // the name's middle
  const textX = pill ? x0 + padX : x0 + dotR * 2 + gap;
  const subY = y0 + bh + fs * 0.55;
  return <g className={"room-name ctl-" + k}>
    <title>{label}</title>
    {pill && <rect x={x0} y={y0} width={bw} height={h} rx={h / 2} className="ctl-pill" strokeWidth={1.4 * px} style={{ pointerEvents: "none" }} />}
    {!pill && <circle cx={x0 + dotR} cy={rowY} r={dotR} className="ctl-dot" style={{ pointerEvents: "none" }} />}
    <text ref={ref} x={textX} y={rowY} fontSize={nfs} className={"room-label" + (movable ? " movable" : "") + (pill ? " in-pill" : "")} strokeWidth={3 * px}
      textAnchor="start" dominantBaseline="central" style={{ pointerEvents: "none" }}>{r.name}</text>
    {!pill && <text x={textX} y={y0 + row + capH / 2} fontSize={capFs} className="ctl-cap" strokeWidth={3 * px} dominantBaseline="central" style={{ pointerEvents: "none" }}>{CTL_TEXT[k]}</text>}
    {sub && <text x={pill ? x0 + bw / 2 : textX} y={subY} fontSize={capFs} className="room-sub" textAnchor={pill ? "middle" : "start"} dominantBaseline="central" style={{ pointerEvents: "none" }}>manual only</text>}
    {onCtl && <rect x={x0 - 4 * px} y={y0 - 4 * px} width={bw + 8 * px} height={bh + 8 * px} className="tap" fill="transparent" style={{ pointerEvents: "all", cursor: "pointer" }} onPointerDown={onCtl}><title>{label}</title></rect>}
  </g>;
}

// A show / hide button with a menu (lights, sensors): the button shows or hides them; the arrow picks device and
// name, the device only, or the name only. value: false | "both" | "device" | "name" (true = "both").
const SHOW_MODES = [["both", "Device and name"], ["device", "Device only"], ["name", "Name only"]];
// (Control: modes = CTL_MODES, norm = ctlMode: the name in a pill, or a dot and a caption)
export const CTL_MODES = [["pill", "Name in a pill"], ["caption", "Dot and caption"]];
export function ShowSplit({ label, icon, value, onChange, tip, modes = SHOW_MODES, norm = showMode, what }) {
  const [open, setOpen] = useState(false);
  const last = useRef(norm(value) || modes[0][0]);
  const mode = norm(value);
  if (mode) last.current = mode;
  const ref = useRef(null);
  useEffect(() => {
    if (!open) return;
    const close = e => { if (ref.current && !ref.current.contains(e.target)) setOpen(false); };
    window.addEventListener("pointerdown", close);
    return () => window.removeEventListener("pointerdown", close);
  }, [open]);
  return <div className={"show-split" + (mode ? " on" : "")} ref={ref}>
    <button type="button" className="btn small" aria-pressed={!!mode} data-tip={tip} onClick={() => onChange(mode ? false : last.current)}>{icon}{label}</button>
    <button type="button" className="btn small caret" aria-pressed={!!mode} aria-label={what || `How ${label.toLowerCase()} are shown`} aria-expanded={open} onClick={() => setOpen(o => !o)}>
      <svg viewBox="0 0 10 10" width="9" height="9" aria-hidden="true"><path d="M2 3.5l3 3 3-3" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" /></svg></button>
    {open && <div className="show-menu" role="menu">
      {modes.map(([k, t]) => <button key={k} type="button" role="menuitemradio" aria-checked={mode === k} onClick={() => { onChange(k); setOpen(false); }}>{t}</button>)}
      <button type="button" role="menuitemradio" aria-checked={!mode} onClick={() => { onChange(false); setOpen(false); }}>Hidden</button>
    </div>}
  </div>;
}
