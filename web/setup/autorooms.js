// Finds rooms and doorways in a floorplan picture, in the browser. Works on plain pixel arrays (no canvas here),
// so it can be tested in Node.
//
//   findRooms({ data, width, height }, { mPerPx, door (widest gap to close, m), thin, square, minArea })
//     -> { rooms: [ { points: [[x, y], ...] (pixels), area (m2) } ], openings: [ { x, y, a, b, width (m) } ] }
//
// How: dark pixels are walls (Otsu threshold). Small dark specks (text, symbols) and, optionally, thin lines
// (furniture, dimensions) are dropped. Walls are thickened by about half a door's width so doorways close, and
// each enclosed light area that doesn't reach the picture's edge is a room. Rooms then grow back into the walls
// until they meet, so neighbours share an edge, and each outline is traced, simplified and (optionally) squared
// up. Where two rooms meet in a gap in the wall, there is a doorway. Rooms stop at their walls' faces, so the
// wall is left as a gap between neighbours (on the plan, edges that meet are open plan).

export function grayOf({ data, width, height }) {
  const g = new Uint8Array(width * height);
  for (let i = 0, j = 0; i < g.length; i++, j += 4) {
    const a = data[j + 3] / 255;   // transparent counts as white paper
    g[i] = Math.round((0.299 * data[j] + 0.587 * data[j + 1] + 0.114 * data[j + 2]) * a + 255 * (1 - a));
  }
  return g;
}

export function otsu(g) {
  const h = new Float64Array(256);
  for (const v of g) h[v]++;
  const n = g.length;
  let sum = 0; for (let i = 0; i < 256; i++) sum += i * h[i];
  let sb = 0, wb = 0, best = 0, t = 127;
  for (let i = 0; i < 256; i++) {
    wb += h[i]; if (!wb) continue;
    const wf = n - wb; if (!wf) break;
    sb += i * h[i];
    const mb = sb / wb, mf = (sum - sb) / wf, v = wb * wf * (mb - mf) * (mb - mf);
    if (v > best) { best = v; t = i; }
  }
  return t;
}

// connected components of mask (4-connected, or 8 with diag); returns { label: Int32Array (0 = none), count, info[] }
function components(mask, w, h, value = 1, diag = false) {
  const label = new Int32Array(w * h), info = [null];
  const stack = new Int32Array(w * h);
  let count = 0;
  for (let s = 0; s < mask.length; s++) {
    if (mask[s] !== value || label[s]) continue;
    count++;
    let sp = 0, area = 0, x0 = w, y0 = h, x1 = -1, y1 = -1, edge = false;
    stack[sp++] = s; label[s] = count;
    while (sp) {
      const p = stack[--sp], x = p % w, y = (p - x) / w;
      area++;
      if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
      if (x === 0 || y === 0 || x === w - 1 || y === h - 1) edge = true;
      if (x > 0 && mask[p - 1] === value && !label[p - 1]) { label[p - 1] = count; stack[sp++] = p - 1; }
      if (x < w - 1 && mask[p + 1] === value && !label[p + 1]) { label[p + 1] = count; stack[sp++] = p + 1; }
      if (y > 0 && mask[p - w] === value && !label[p - w]) { label[p - w] = count; stack[sp++] = p - w; }
      if (y < h - 1 && mask[p + w] === value && !label[p + w]) { label[p + w] = count; stack[sp++] = p + w; }
      if (diag) for (const q of [y > 0 && x > 0 ? p - w - 1 : -1, y > 0 && x < w - 1 ? p - w + 1 : -1, y < h - 1 && x > 0 ? p + w - 1 : -1, y < h - 1 && x < w - 1 ? p + w + 1 : -1]) {
        if (q >= 0 && mask[q] === value && !label[q]) { label[q] = count; stack[sp++] = q; }
      }
    }
    info.push({ area, x0, y0, x1, y1, edge });
  }
  return { label, count, info };
}

// chamfer distance (in pixels) from every pixel to the nearest pixel where mask is 1
function distance(mask, w, h) {
  const INF = 1e9, d = new Float32Array(w * h);
  for (let i = 0; i < d.length; i++) d[i] = mask[i] ? 0 : INF;
  const A = 1, B = Math.SQRT2;
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const i = y * w + x; let v = d[i];
    if (x > 0) v = Math.min(v, d[i - 1] + A);
    if (y > 0) { v = Math.min(v, d[i - w] + A); if (x > 0) v = Math.min(v, d[i - w - 1] + B); if (x < w - 1) v = Math.min(v, d[i - w + 1] + B); }
    d[i] = v;
  }
  for (let y = h - 1; y >= 0; y--) for (let x = w - 1; x >= 0; x--) {
    const i = y * w + x; let v = d[i];
    if (x < w - 1) v = Math.min(v, d[i + 1] + A);
    if (y < h - 1) { v = Math.min(v, d[i + w] + A); if (x < w - 1) v = Math.min(v, d[i + w + 1] + B); if (x > 0) v = Math.min(v, d[i + w - 1] + B); }
    d[i] = v;
  }
  return d;
}

// square distance (Chebyshev) from each pixel of room id to the nearest pixel outside it, inside its bounding box
function insideDepth(lab, w, id, bb) {
  const bw = bb.x1 - bb.x0 + 3, bh = bb.y1 - bb.y0 + 3, d = new Float32Array(bw * bh);
  for (let y = 0; y < bh; y++) for (let x = 0; x < bw; x++) {
    const X = x + bb.x0 - 1, Y = y + bb.y0 - 1;
    d[y * bw + x] = X >= 0 && Y >= 0 && X < w && lab[Y * w + X] === id ? 1e9 : 0;
  }
  for (let y = 1; y < bh; y++) for (let x = 1; x < bw - 1; x++) { const i = y * bw + x; d[i] = Math.min(d[i], d[i - 1] + 1, d[i - bw] + 1, d[i - bw - 1] + 1, d[i - bw + 1] + 1); }
  for (let y = bh - 2; y >= 0; y--) for (let x = bw - 2; x >= 1; x--) { const i = y * bw + x; d[i] = Math.min(d[i], d[i + 1] + 1, d[i + bw] + 1, d[i + bw + 1] + 1, d[i + bw - 1] + 1); }
  return { d, bw, bh };
}
// remove parts of a room narrower than 2r + 1 pixels (a bump out through a doorway): erode and dilate by a square
function trim(lab, w, id, bb, r) {
  const { d, bw, bh } = insideDepth(lab, w, id, bb);
  const core = new Float32Array(bw * bh);
  for (let i = 0; i < d.length; i++) core[i] = d[i] > r ? 0 : 1e9;   // 0 where the core is
  for (let y = 1; y < bh; y++) for (let x = 1; x < bw - 1; x++) { const i = y * bw + x; core[i] = Math.min(core[i], core[i - 1] + 1, core[i - bw] + 1, core[i - bw - 1] + 1, core[i - bw + 1] + 1); }
  for (let y = bh - 2; y >= 0; y--) for (let x = bw - 2; x >= 1; x--) { const i = y * bw + x; core[i] = Math.min(core[i], core[i + 1] + 1, core[i + bw] + 1, core[i + bw + 1] + 1, core[i + bw - 1] + 1); }
  for (let y = 0; y < bh; y++) for (let x = 0; x < bw; x++) {
    const X = x + bb.x0 - 1, Y = y + bb.y0 - 1;
    if (X < 0 || Y < 0 || X >= w) continue;
    const i = Y * w + X;
    if (lab[i] === id && core[y * bw + x] > r) lab[i] = -id;   // trimmed (kept apart, so doorways still find both rooms)
  }
}

// outer outline of the pixels where lab[i] === id, inside its bounding box: pixel edges chained into loops
function outline(lab, w, id, bb) {
  const key = (x, y) => y * (w + 1) + x;
  const next = new Map();
  const at = (x, y) => x >= 0 && y >= 0 && x < w && lab[y * w + x] === id;
  const add = (x0, y0, x1, y1) => { const k = key(x0, y0); const l = next.get(k); if (l) l.push([x1, y1]); else next.set(k, [[x1, y1]]); };
  for (let y = bb.y0; y <= bb.y1; y++) for (let x = bb.x0; x <= bb.x1; x++) {
    if (!at(x, y)) continue;
    if (!at(x, y - 1)) add(x, y, x + 1, y);
    if (!at(x + 1, y)) add(x + 1, y, x + 1, y + 1);
    if (!at(x, y + 1)) add(x + 1, y + 1, x, y + 1);
    if (!at(x - 1, y)) add(x, y + 1, x, y);
  }
  let best = null, bestArea = 0;
  for (const [k0] of next) {
    if (!next.get(k0) || !next.get(k0).length) continue;
    const loop = [];
    let k = k0, guard = 0;
    let x = k0 % (w + 1), y = (k0 - x) / (w + 1);
    while (guard++ < 1e7) {
      const l = next.get(k);
      if (!l || !l.length) break;
      const [nx, ny] = l.pop();
      loop.push([x, y]);
      x = nx; y = ny; k = key(x, y);
      if (k === k0) break;
    }
    if (loop.length < 4) continue;
    let a = 0;
    for (let i = 0, j = loop.length - 1; i < loop.length; j = i++) a += (loop[j][0] + loop[i][0]) * (loop[j][1] - loop[i][1]);
    if (Math.abs(a) > bestArea) { bestArea = Math.abs(a); best = loop; }
  }
  return best || [];
}

function simplify(pts, eps) {
  if (pts.length < 4) return pts;
  // split the closed loop at its two farthest points, simplify each half (Douglas-Peucker)
  let far = 0, fd = -1;
  for (let i = 1; i < pts.length; i++) { const d = (pts[i][0] - pts[0][0]) ** 2 + (pts[i][1] - pts[0][1]) ** 2; if (d > fd) { fd = d; far = i; } }
  const dp = line => {
    if (line.length < 3) return line;
    const [a, b] = [line[0], line[line.length - 1]];
    const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy) || 1;
    let mi = 0, md = -1;
    for (let i = 1; i < line.length - 1; i++) { const d = Math.abs(dy * line[i][0] - dx * line[i][1] + b[0] * a[1] - b[1] * a[0]) / len; if (d > md) { md = d; mi = i; } }
    if (md <= eps) return [a, b];
    const l = dp(line.slice(0, mi + 1)), r = dp(line.slice(mi));
    return [...l.slice(0, -1), ...r];
  };
  const first = dp(pts.slice(0, far + 1)), second = dp([...pts.slice(far), pts[0]]);
  return [...first.slice(0, -1), ...second.slice(0, -1)];
}

// make nearly level / upright walls exactly so, and drop corners that end up in a straight line
function squareUp(pts, tolDeg = 12) {
  const p = pts.map(q => [...q]), n = p.length;
  const tol = Math.tan((tolDeg * Math.PI) / 180);
  for (let i = 0; i < n; i++) {
    const a = p[i], b = p[(i + 1) % n];
    const dx = b[0] - a[0], dy = b[1] - a[1];
    if (Math.abs(dy) <= Math.abs(dx) * tol) { const y = (a[1] + b[1]) / 2; a[1] = y; b[1] = y; }
    else if (Math.abs(dx) <= Math.abs(dy) * tol) { const x = (a[0] + b[0]) / 2; a[0] = x; b[0] = x; }
  }
  return dropStraight(p);
}
// corners within eps of each other across (x) or down (y) line up: small steps where a doorway pulled an edge
function clusterSnap(pts, eps) {
  const snapAxis = k => {
    const vals = pts.map((p, i) => [p[k], i]).sort((a, b) => a[0] - b[0]);
    let group = [vals[0]];
    const flush = () => { const m = group.reduce((s, v) => s + v[0], 0) / group.length; for (const v of group) pts[v[1]][k] = m; };
    for (let i = 1; i < vals.length; i++) {
      if (vals[i][0] - group[group.length - 1][0] <= eps) group.push(vals[i]); else { flush(); group = [vals[i]]; }
    }
    flush();
  };
  if (pts.length) { snapAxis(0); snapAxis(1); }
  return pts;
}
function dropStraight(p, minLen = 0) {
  let out = p.slice(), changed = true;
  while (changed && out.length > 3) {
    changed = false;
    for (let i = 0; i < out.length && out.length > 3; i++) {
      const a = out[(i - 1 + out.length) % out.length], b = out[i], c = out[(i + 1) % out.length];
      const cross = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]);
      const short = Math.hypot(c[0] - b[0], c[1] - b[1]) < minLen;
      if (Math.abs(cross) < 1e-6 || short) { out.splice(i, 1); changed = true; break; }
    }
  }
  return out;
}

export function findRooms(img, opt = {}) {
  const { width: w, height: h } = img;
  const mPerPx = opt.mPerPx || 0.02, pxPerM = 1 / mPerPx;
  const door = opt.door || 0.8, minArea = opt.minArea ?? 1.2;
  const g = grayOf(img);
  const t = Math.min(otsu(g), 200);
  let wall = new Uint8Array(w * h);
  for (let i = 0; i < g.length; i++) wall[i] = g[i] <= t ? 1 : 0;
  // thin lines (furniture, dimensions, hatching): an opening (erode, then dilate) removes lines under ~3 px
  if (opt.thin !== false) {
    const r = Math.max(1, Math.round(0.03 * pxPerM));
    const d = distance(wall.map(v => 1 - v), w, h);   // distance to paper
    const core = new Uint8Array(w * h);
    for (let i = 0; i < core.length; i++) core[i] = wall[i] && d[i] > r ? 1 : 0;
    const back = distance(core, w, h);
    for (let i = 0; i < wall.length; i++) wall[i] = wall[i] && back[i] <= r + 1 ? 1 : 0;
  }
  // specks: text and symbols are small separate marks
  const wc = components(wall, w, h);
  const speck = 0.7 * pxPerM;
  for (let i = 0; i < wall.length; i++) {
    const c = wc.label[i] && wc.info[wc.label[i]];
    if (c && Math.max(c.x1 - c.x0, c.y1 - c.y0) < speck) wall[i] = 0;
  }
  // close the doorways
  const reach = (door * 0.5 + 0.02) * pxPerM;   // gaps up to a door wide close; rooms and halls wider than that stay
  const dw = distance(wall, w, h);
  const free = new Uint8Array(w * h);
  for (let i = 0; i < free.length; i++) free[i] = dw[i] > reach ? 1 : 0;
  const fc = components(free, w, h);
  const keep = new Int32Array(fc.count + 1);
  const rooms = [];
  for (let c = 1; c <= fc.count; c++) {
    const inf = fc.info[c];
    if (inf.edge) continue;                                    // reaches the picture's edge: outside
    if (inf.area > 0.7 * w * h) continue;
    // the room's true size is about its area grown back by `reach` all round; judge it on the box for now
    const m2 = ((inf.x1 - inf.x0 + 1 + 2 * reach) * (inf.y1 - inf.y0 + 1 + 2 * reach)) * mPerPx * mPerPx;
    if (m2 < minArea) continue;
    rooms.push(c); keep[c] = rooms.length;
  }
  // grow every open area back (the rooms, and the outside and anything dropped, which compete as -1): first
  // across the paper until they meet, so rooms fill their corners and split doorways in the middle, then into
  // the walls by up to 25 cm, so neighbours meet in the middle of the wall between them
  const lab = new Int32Array(w * h);
  let queue = [];
  for (let i = 0; i < lab.length; i++) if (fc.label[i]) { lab[i] = keep[fc.label[i]] || -1; queue.push(i); }
  const grow = (into, steps) => {
    for (let step = 0; step < steps && queue.length; step++) {
      const nq = [];
      for (const p of queue) {
        const x = p % w, l = lab[p];
        if (x > 0 && !lab[p - 1] && into(p - 1)) { lab[p - 1] = l; nq.push(p - 1); }
        if (x < w - 1 && !lab[p + 1] && into(p + 1)) { lab[p + 1] = l; nq.push(p + 1); }
        if (p >= w && !lab[p - w] && into(p - w)) { lab[p - w] = l; nq.push(p - w); }
        if (p < w * (h - 1) && !lab[p + w] && into(p + w)) { lab[p + w] = l; nq.push(p + w); }
      }
      queue = nq;
    }
  };
  grow(q => !wall[q], 1e9);
  // (not into the walls: rooms stop at the wall's face, so the wall stays a gap between neighbours. On the plan a
  // gap is a wall that needs a door, and rooms whose edges meet are open plan.)
  for (let i = 0; i < lab.length; i++) if (lab[i] < 0) lab[i] = 0;
  // outlines
  const out = [];
  const bbs = rooms.map(() => ({ x0: w, y0: h, x1: -1, y1: -1, n: 0 }));
  for (let i = 0; i < lab.length; i++) {
    if (!lab[i]) continue;
    const b = bbs[lab[i] - 1], x = i % w, y = (i - x) / w;
    if (x < b.x0) b.x0 = x; if (x > b.x1) b.x1 = x; if (y < b.y0) b.y0 = y; if (y > b.y1) b.y1 = y; b.n++;
  }
  const eps = Math.max(1.5, 0.08 * pxPerM);
  const idOf = [];
  const cut = Math.round(0.15 * pxPerM);
  rooms.forEach((_, k) => trim(lab, w, k + 1, bbs[k], cut));
  rooms.forEach((_, k) => {
    let pts = simplify(outline(lab, w, k + 1, bbs[k]), eps);
    if (opt.square !== false) pts = squareUp(clusterSnap(squareUp(pts), Math.max(2, 0.1 * pxPerM)));
    pts = dropStraight(pts, 0.15 * pxPerM);
    if (pts.length < 3) return;
    idOf[k + 1] = out.length;
    out.push({ points: pts, area: bbs[k].n * mPerPx * mPerPx });
  });
  // doorways: where two rooms meet and the drawing has no wall, in runs at least 0.45 m long
  const gap = new Uint8Array(w * h), pairOf = new Map();
  for (let p = 0; p < lab.length; p++) {
    const a = Math.abs(lab[p]);
    if (!a || idOf[a] === undefined) continue;
    const x = p % w;
    for (const q of [x < w - 1 ? p + 1 : -1, p < w * (h - 1) ? p + w : -1]) {
      if (q < 0) continue;
      const b = Math.abs(lab[q]);
      if (!b || b === a || idOf[b] === undefined) continue;
      if (!wall[p] && !wall[q]) { gap[p] = 1; pairOf.set(p, a < b ? [a, b] : [b, a]); }
    }
  }
  const gc = components(gap, w, h, 1, true);   // the line where two rooms meet can step sideways a pixel
  const openings = [], minRun = 0.45 * pxPerM;
  const groups = new Map();
  for (let p = 0; p < gap.length; p++) {
    const c = gc.label[p];
    if (!c) continue;
    const pr = pairOf.get(p), key = c + ":" + pr.join(",");
    const x = p % w, y = (p - x) / w;
    const gr = groups.get(key) || { pr, x0: x, x1: x, y0: y, y1: y, sx: 0, sy: 0, n: 0 };
    gr.x0 = Math.min(gr.x0, x); gr.x1 = Math.max(gr.x1, x); gr.y0 = Math.min(gr.y0, y); gr.y1 = Math.max(gr.y1, y);
    gr.sx += x; gr.sy += y; gr.n++;
    groups.set(key, gr);
  }
  for (const gr of groups.values()) {
    const len = Math.max(gr.x1 - gr.x0, gr.y1 - gr.y0) + 1;
    if (len < minRun) continue;
    openings.push({ x: gr.sx / gr.n + 0.5, y: gr.sy / gr.n + 0.5, a: idOf[gr.pr[0]], b: idOf[gr.pr[1]], width: len * mPerPx });
  }
  // one opening per pair of rooms per stretch of wall: merge ones closer than a door's width
  const merged = [];
  for (const o of openings.sort((p, q) => q.width - p.width)) {
    if (merged.some(m => m.a === o.a && m.b === o.b && Math.hypot(m.x - o.x, m.y - o.y) < door * pxPerM)) continue;
    merged.push(o);
  }
  return { rooms: out, openings: merged, threshold: t };
}
