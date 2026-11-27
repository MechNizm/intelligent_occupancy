// The room finder (web/setup/autorooms.js) on drawn plans: node tests/autorooms.test.mjs
import { findRooms } from "../web/setup/autorooms.js";
let n = 0;
const ok = (c, msg) => { n++; if (!c) { console.error("FAIL autorooms: " + msg); process.exit(1); } };

// a plan at 50 px per metre: walls 8 px (16 cm), outside walls 12 px, doorways 45 px (90 cm), with text, a door
// swing, furniture in thin lines and a margin round it
function plan(draw, W = 700, H = 500) {
  const data = new Uint8ClampedArray(W * H * 4).fill(255);
  const px = (x, y, v = 20) => { if (x < 0 || y < 0 || x >= W || y >= H) return; const i = (y * W + x) * 4; data[i] = data[i + 1] = data[i + 2] = v; };
  const box = (x0, y0, x1, y1, v) => { for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) px(x, y, v); };
  const clear = (x0, y0, x1, y1) => box(x0, y0, x1, y1, 255);
  draw({ box, clear, px, W, H });
  return { data, width: W, height: H };
}
const M = 50;   // px per m
const house = plan(({ box, clear, px }) => {
  const X0 = 50, Y0 = 50;                     // 12 m x 8 m house
  box(X0, Y0, X0 + 600, Y0 + 12); box(X0, Y0 + 388, X0 + 600, Y0 + 400); box(X0, Y0, X0 + 12, Y0 + 400); box(X0 + 588, Y0, X0 + 600, Y0 + 400);
  box(X0 + 246, Y0, X0 + 254, Y0 + 400);      // wall at 5 m: hall | the rest
  box(X0 + 250, Y0 + 196, X0 + 600, Y0 + 204); // wall at 4 m across the right side: kitchen above, living below
  clear(X0 + 246, Y0 + 70, X0 + 254, Y0 + 115);   // door hall -> kitchen
  clear(X0 + 246, Y0 + 280, X0 + 254, Y0 + 325);  // door hall -> living
  clear(X0 + 400, Y0 + 196, X0 + 490, Y0 + 204);  // wide archway kitchen -> living (1.8 m)
  clear(X0 + 100, Y0 + 388, X0 + 145, Y0 + 400);  // front door (to outside)
  // a door swing in the hall -> kitchen doorway (thin arc) and its leaf
  for (let a = 0; a <= 90; a++) { const r = 45, t = a * Math.PI / 180; px(Math.round(X0 + 254 + r * Math.sin(t)), Math.round(Y0 + 70 + r * Math.cos(t)), 60); }
  // text in each room
  for (const [x, y] of [[X0 + 80, Y0 + 180], [X0 + 380, Y0 + 90], [X0 + 380, Y0 + 300]]) for (let k = 0; k < 6; k++) box(x + k * 9, y, x + k * 9 + 6, y + 10);
  // furniture in thin lines: a 1 px table outline in the living room
  for (let x = X0 + 300; x < X0 + 380; x++) { px(x, Y0 + 260, 80); px(x, Y0 + 320, 80); }
  for (let y = Y0 + 260; y < Y0 + 320; y++) { px(X0 + 300, y, 80); px(X0 + 380, y, 80); }
});
// default (doorways up to 0.8 m... here 0.9 m doors, so 1.0): the 1.8 m archway is open, kitchen and living are one
const r2 = findRooms(house, { mPerPx: 1 / M, door: 1.0 });
ok(r2.rooms.length === 2, `archway left open: two rooms, got ${r2.rooms.length}`);
ok(r2.openings.length === 2, `two doors from the hall, got ${r2.openings.length}`);
// closing gaps up to 2 m: three rooms and the archway between kitchen and living
const r = findRooms(house, { mPerPx: 1 / M, door: 2.0 });
ok(r.rooms.length === 3, `three rooms, got ${r.rooms.length}`);
const bb = p => { const xs = p.map(q => q[0] / M - 1), ys = p.map(q => q[1] / M - 1); return [Math.min(...xs), Math.min(...ys), Math.max(...xs), Math.max(...ys)].map(v => Math.round(v * 10) / 10); };
const boxes = r.rooms.map(x => bb(x.points)).sort((a, b) => a[0] - b[0] || a[1] - b[1]);
const near = (a, b, tol = 0.35) => a.every((v, i) => Math.abs(v - b[i]) <= tol);
const has = (want, name) => ok(boxes.some(b => near(b, want)), `${name} about ${want}: found ${JSON.stringify(boxes)}`);
has([0, 0, 5, 8], "hall"); has([5, 0, 12, 4], "kitchen"); has([5, 4, 12, 8], "living");
ok(r.rooms.every(x => x.points.length === 4), "squared up to four corners each: " + r.rooms.map(x => x.points.length));
ok(r.openings.length === 3, `three doorways between rooms (not the front door), got ${r.openings.length}`);
const wide = r.openings.find(o => o.width > 1.4);
ok(wide && Math.abs(wide.width - 1.8) < 0.3, "the archway is about 1.8 m wide");
ok(r.openings.filter(o => o.width < 1.2).length === 2, "two door-sized gaps");
const hall = boxes.find(b => near(b, [0, 0, 5, 8])), kit = boxes.find(b => near(b, [5, 0, 12, 4]));
ok(kit[0] - hall[2] > 0.08 && kit[0] - hall[2] < 0.3, "hall and kitchen stop at the wall's faces, leaving the wall as a gap: " + (kit[0] - hall[2]).toFixed(2));

// a 1 m wide corridor between two rooms survives the default (0.8 m)
const cor = plan(({ box, clear }) => {
  box(50, 50, 650, 60); box(50, 400, 650, 410); box(50, 50, 60, 410); box(640, 50, 650, 410);
  box(250, 50, 260, 410); box(310, 50, 320, 410);           // corridor 250..320 = 1.0 m between the walls' centres
  clear(250, 200, 260, 240); clear(310, 300, 320, 340);       // doors into it from each side (0.8 m)
});
const rc = findRooms(cor, { mPerPx: 1 / M });
ok(rc.rooms.length === 3, `two rooms and a corridor, got ${rc.rooms.length}`);
ok(rc.openings.length === 2, `a door each side of the corridor, got ${rc.openings.length}`);

// an L-shaped room keeps six corners
const ell = plan(({ box }) => {
  box(50, 50, 450, 60); box(50, 50, 60, 400); box(50, 390, 250, 400); box(250, 250, 260, 400); box(250, 250, 450, 260); box(440, 50, 450, 260);
});
const rl = findRooms(ell, { mPerPx: 1 / M });
ok(rl.rooms.length === 1 && rl.rooms[0].points.length === 6, "L-shaped room with six corners, got " + rl.rooms.map(x => x.points.length));

// nothing drawn: nothing found
ok(findRooms(plan(() => {}), { mPerPx: 1 / M }).rooms.length === 0, "blank picture: no rooms");
console.log(`ok   autorooms.test.mjs (${n} checks)`);
