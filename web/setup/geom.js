// Floorplan geometry, in metres. Rooms are polygons [[x, y], ...]; y grows downwards (as on screen).
export const snapTo = (v, g) => Math.round(v / g) * g;
export const round = v => Math.round(v * 1000) / 1000;

export function inPolygon([x, y], pts) {
  let inside = false;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    const [xi, yi] = pts[i], [xj, yj] = pts[j];
    if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

export function area(pts) {
  let a = 0;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) a += (pts[j][0] + pts[i][0]) * (pts[j][1] - pts[i][1]);
  return Math.abs(a / 2);
}

export function centroid(pts) {
  let a = 0, cx = 0, cy = 0;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    const f = pts[j][0] * pts[i][1] - pts[i][0] * pts[j][1];
    a += f; cx += (pts[j][0] + pts[i][0]) * f; cy += (pts[j][1] + pts[i][1]) * f;
  }
  if (Math.abs(a) < 1e-9) { const n = pts.length; return [pts.reduce((s, p) => s + p[0], 0) / n, pts.reduce((s, p) => s + p[1], 0) / n]; }
  a *= 3;
  const c = [cx / a, cy / a];
  if (inPolygon(c, pts)) return c;
  // an L-shaped room's centroid can fall outside it: use the middle of the widest row through the room
  const ys = pts.map(p => p[1]); const y = (Math.min(...ys) + Math.max(...ys)) / 2;
  const xs = [];
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    const [x1, y1] = pts[j], [x2, y2] = pts[i];
    if ((y1 > y) !== (y2 > y)) xs.push(x1 + ((y - y1) * (x2 - x1)) / (y2 - y1));
  }
  xs.sort((p, q) => p - q);
  let best = null;
  for (let i = 0; i + 1 < xs.length; i += 2) if (!best || xs[i + 1] - xs[i] > best[1] - best[0]) best = [xs[i], xs[i + 1]];
  return best ? [(best[0] + best[1]) / 2, y] : c;
}

// nearest point on segment ab to p, and the distance
export function nearestOnSegment(p, a, b) {
  const dx = b[0] - a[0], dy = b[1] - a[1];
  const len2 = dx * dx + dy * dy;
  let t = len2 ? ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2 : 0;
  t = Math.max(0, Math.min(1, t));
  const q = [a[0] + t * dx, a[1] + t * dy];
  return { point: q, dist: Math.hypot(p[0] - q[0], p[1] - q[1]), t, angle: Math.atan2(dy, dx) };
}

// nearest point on a room's walls
export function nearestWall(p, pts) {
  let best = null;
  for (let i = 0; i < pts.length; i++) {
    const r = nearestOnSegment(p, pts[i], pts[(i + 1) % pts.length]);
    if (!best || r.dist < best.dist) best = { ...r, edge: i };
  }
  return best;
}

export function roomAt(p, rooms) {
  // the smallest room containing the point (a room drawn inside a bigger one wins)
  let best = null;
  for (const r of rooms) if (inPolygon(p, r.points) && (!best || area(r.points) < area(best.points))) best = r;
  return best;
}

// rooms whose walls pass within tol of p, nearest first
export function roomsNear(p, rooms, tol) {
  return rooms.map(r => ({ room: r, wall: nearestWall(p, r.points) }))
    .filter(x => x.wall.dist <= tol || inPolygon(p, x.room.points) && x.wall.dist <= tol * 2)
    .sort((a, b) => a.wall.dist - b.wall.dist);
}

// is point p inside a sensor's coverage (circle, or a cone of `cone` degrees facing `dir` degrees)
export function inCoverage(p, s) {
  const dx = p[0] - s.x, dy = p[1] - s.y;
  const d = Math.hypot(dx, dy);
  if (d > s.radius) return false;
  if ((s.cone ?? 360) >= 360 || d < 1e-6) return true;
  const a = (Math.atan2(dy, dx) * 180) / Math.PI;
  let diff = Math.abs(((a - (s.dir || 0)) % 360 + 540) % 360 - 180);
  return diff <= s.cone / 2;
}

// rooms a sensor covers: at least 1 m2 of the room, or a quarter of a small room, lies in its coverage. It sees
// no further than the walls of the space it is in: its own room and the rooms open plan to it (edges that
// touch); a wall (a gap between rooms, doors included: they can be shut) stops it. A sensor outside every room
// isn't limited. pairs: openPlanPairs(rooms), when the caller has them already.
export function coveredRooms(s, rooms, pairs) {
  const step = 0.2, cell = step * step, out = [];
  const sp = spaceAt(sensorPoint(s, rooms), rooms, pairs);
  for (const r of rooms) {
    if (sp && !sp.ids.has(r.id)) continue;
    const xs = r.points.map(p => p[0]), ys = r.points.map(p => p[1]);
    const x0 = Math.max(Math.min(...xs), s.x - s.radius), x1 = Math.min(Math.max(...xs), s.x + s.radius);
    const y0 = Math.max(Math.min(...ys), s.y - s.radius), y1 = Math.min(Math.max(...ys), s.y + s.radius);
    if (x0 >= x1 || y0 >= y1) continue;
    let hit = 0;
    for (let x = x0 + step / 2; x < x1; x += step) for (let y = y0 + step / 2; y < y1; y += step) {
      if (inCoverage([x, y], s) && inPolygon([x, y], r.points)) hit += cell;
    }
    if (hit >= Math.min(1, area(r.points) * 0.25)) out.push(r.id);
  }
  return out;
}

// the path of a sensor's coverage, in metres, for an svg path (scaled by the caller)
export function coveragePath(s, k = 1) {
  const r = s.radius * k, cx = s.x * k, cy = s.y * k;
  if ((s.cone ?? 360) >= 360) return `M${cx - r} ${cy}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0z`;
  const a0 = ((s.dir - s.cone / 2) * Math.PI) / 180, a1 = ((s.dir + s.cone / 2) * Math.PI) / 180;
  const p0 = [cx + r * Math.cos(a0), cy + r * Math.sin(a0)], p1 = [cx + r * Math.cos(a1), cy + r * Math.sin(a1)];
  return `M${cx} ${cy}L${p0[0]} ${p0[1]}A${r} ${r} 0 ${s.cone > 180 ? 1 : 0} 1 ${p1[0]} ${p1[1]}z`;
}

export const newId = prefix => prefix + Math.random().toString(36).slice(2, 8);

// Cut a room in two along the line through a and b. Returns [first, second, [cutStart, cutEnd]] or null when the
// line doesn't cross the room in exactly two places.
export function splitPolygon(pts, a, b) {
  const dx = b[0] - a[0], dy = b[1] - a[1];
  if (Math.hypot(dx, dy) < 1e-6) return null;
  const side = p => dx * (p[1] - a[1]) - dy * (p[0] - a[0]);
  const hits = [];
  for (let i = 0; i < pts.length; i++) {
    const p = pts[i], q = pts[(i + 1) % pts.length];
    const sp = side(p), sq = side(q);
    if ((sp < 0 && sq > 0) || (sp > 0 && sq < 0)) {
      const t = sp / (sp - sq);
      hits.push({ i, pt: [round(p[0] + t * (q[0] - p[0])), round(p[1] + t * (q[1] - p[1]))] });
    } else if (sp === 0 && sq !== 0) hits.push({ i: (i - 1 + pts.length) % pts.length, pt: p.slice(), at: true });
  }
  if (hits.length !== 2) return null;
  const [h1, h2] = hits;
  const walk = (from, to) => {   // from after hit `from` round to hit `to`
    const out = [from.pt];
    let k = (from.i + 1) % pts.length;
    while (true) {
      if (!(to.at && pts[k][0] === to.pt[0] && pts[k][1] === to.pt[1]) && !(from.at && pts[k][0] === from.pt[0] && pts[k][1] === from.pt[1])) out.push(pts[k]);
      if (k === to.i) break;
      k = (k + 1) % pts.length;
    }
    out.push(to.pt);
    return out;
  };
  const one = tidy(walk(h1, h2)), two = tidy(walk(h2, h1));
  if (one.length < 3 || two.length < 3 || area(one) < 0.25 || area(two) < 0.25) return null;   // a sliver of a room is no room
  return [one, two, [h1.pt, h2.pt]];
}

// drop corners that lie on a straight line (or double back on it), and repeated points
export function tidy(pts) {
  let out = pts.filter((p, i) => { const q = pts[(i + 1) % pts.length]; return Math.abs(p[0] - q[0]) > 1e-9 || Math.abs(p[1] - q[1]) > 1e-9; });
  for (let changed = true; changed && out.length > 3;) {
    changed = false;
    for (let i = 0; i < out.length; i++) {
      const a = out[(i - 1 + out.length) % out.length], b = out[i], c = out[(i + 1) % out.length];
      if (Math.abs((b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])) < 1e-9) { out.splice(i, 1); changed = true; break; }
    }
  }
  return out;
}

// Rooms whose edges meet are open plan (no wall between them); a gap between two rooms' edges is a wall.
// The same rule as lib/floorplan.lua F.open_pairs. Returns [{ a, b, edge: [[x, y], [x, y]] }] (the shared stretch).
export const TOUCH = 0.03, TOUCH_MIN = 0.3;
function sharedStretch(a, b, c, d) {
  const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy);
  if (len < TOUCH_MIN) return null;
  const ux = dx / len, uy = dy / len;
  const off = p => Math.abs((p[0] - a[0]) * uy - (p[1] - a[1]) * ux);
  if (off(c) > TOUCH || off(d) > TOUCH) return null;
  const t1 = (c[0] - a[0]) * ux + (c[1] - a[1]) * uy, t2 = (d[0] - a[0]) * ux + (d[1] - a[1]) * uy;
  const lo = Math.max(0, Math.min(t1, t2)), hi = Math.min(len, Math.max(t1, t2));
  if (hi - lo < TOUCH_MIN) return null;
  return [[a[0] + ux * lo, a[1] + uy * lo], [a[0] + ux * hi, a[1] + uy * hi]];
}
export function openPlanPairs(rooms) {
  const out = [];
  for (let i = 0; i < rooms.length; i++) for (let j = i + 1; j < rooms.length; j++) {
    const A = rooms[i], B = rooms[j];
    if (A.floor !== B.floor) continue;
    const edges = [];
    for (let k = 0; k < A.points.length; k++) for (let m = 0; m < B.points.length; m++) {
      const e = sharedStretch(A.points[k], A.points[(k + 1) % A.points.length], B.points[m], B.points[(m + 1) % B.points.length]);
      if (e) edges.push(e);
    }
    if (edges.length) out.push({ a: A.id, b: B.id, edges });
  }
  return out;
}

// The open-plan space a point is in: the room it's in (or, on a wall line, the room whose wall is nearest, within
// 0.5 m), and every room joined to it by edges that touch, room to room. Returns { home, ids: Set, rooms } or null.
export function openPlanGroups(rooms, pairs) {
  const next = new Map(rooms.map(r => [r.id, new Set()]));
  for (const x of pairs || openPlanPairs(rooms)) { if (next.has(x.a) && next.has(x.b)) { next.get(x.a).add(x.b); next.get(x.b).add(x.a); } }
  const group = new Map();
  for (const r of rooms) {
    if (group.has(r.id)) continue;
    const ids = new Set([r.id]), stack = [r.id];
    while (stack.length) for (const y of next.get(stack.pop())) if (!ids.has(y)) { ids.add(y); stack.push(y); }
    for (const id of ids) group.set(id, ids);
  }
  return group;
}
export function homeRoom(p, rooms, tol = 0.5) {
  const r = roomAt(p, rooms);
  if (r) return r;
  let best = null;
  for (const x of rooms) { const w = nearestWall(p, x.points); if (w.dist <= tol && (!best || w.dist < best.d)) best = { r: x, d: w.dist }; }
  return best ? best.r : null;
}
export function spaceAt(p, rooms, pairs, groups) {
  const home = homeRoom(p, rooms);
  if (!home) return null;
  const ids = (groups || openPlanGroups(rooms, pairs)).get(home.id) || new Set([home.id]);
  return { home: home.id, ids, rooms: rooms.filter(r => ids.has(r.id)) };
}
// where to look for a sensor's space: the sensor itself, or for one that faces a way (a cone) and is on a wall
// line or a corner (in no room), a little way in front of it, in the room it looks into
export function sensorPoint(s, rooms) {
  const p = [s.x, s.y];
  if ((s.cone ?? 360) >= 360 || roomAt(p, rooms)) return p;
  const a = ((s.dir || 0) * Math.PI) / 180;
  for (const k of [0.3, 0.6, 1]) { const q = [s.x + Math.cos(a) * k, s.y + Math.sin(a) * k]; if (roomAt(q, rooms)) return q; }
  return p;
}
