// Page geometry (web/setup/geom.js): node tests/geom.test.mjs
import { splitPolygon, area, inPolygon, coveredRooms, centroid, openPlanPairs, openPlanGroups, spaceAt } from "../web/setup/geom.js";
let n = 0;
const ok = (c, msg) => { n++; if (!c) { console.error("FAIL geom: " + msg); process.exit(1); } };
const rect = [[0, 0], [10, 0], [10, 8], [0, 8]];
const r = splitPolygon(rect, [0, 4], [10, 4]);
ok(r && area(r[0]) === 40 && area(r[1]) === 40, "rectangle cut in half");
ok(r[0].length === 4 && r[1].length === 4, "two rectangles");
ok(Math.abs(r[2][0][0] - r[2][1][0]) === 10, "the cut runs wall to wall");
const ell = [[0, 0], [6, 0], [6, 3], [3, 3], [3, 6], [0, 6]];
const l = splitPolygon(ell, [3, -1], [3, 7]);
ok(l && area(l[0]) + area(l[1]) === 27, "L cut along its inner wall keeps its area");
ok(l[0].length === 4 && l[1].length === 4, "no slivers left on the cut: " + JSON.stringify(l));
ok(splitPolygon(rect, [20, 0], [20, 5]) === null, "a line that misses the room");
ok(splitPolygon(rect, [0, 0.01], [10, 0.01]) === null, "a cut that leaves almost nothing");
ok(inPolygon([5, 5], rect) && !inPolygon([11, 5], rect), "inside / outside");
ok(inPolygon(centroid(ell), ell), "an L's label point is inside it");
const cov = coveredRooms({ x: 9, y: 4, radius: 3, cone: 360 }, [{ id: "a", points: rect }, { id: "b", points: [[10, 0], [20, 0], [20, 8], [10, 8]] }]);
ok(cov.includes("a") && cov.includes("b"), "a sensor near a wall covers both rooms");
const cone = coveredRooms({ x: 9, y: 4, radius: 3, cone: 90, dir: 0 }, [{ id: "a", points: rect }, { id: "b", points: [[10, 0], [20, 0], [20, 8], [10, 8]] }]);
ok(cone.includes("b") && !cone.includes("a"), "facing right, it sees only the room on the right: " + cone);
// open plan, the same rule as the driver: edges that meet, over 30 cm or more
const R = (id, x, y, w, h) => ({ id, floor: "f1", points: [[x, y], [x + w, y], [x + w, y + h], [x, y + h]] });
const op = openPlanPairs([R("kit", 0, 0, 4, 4), R("din", 4, 0, 4, 4), R("bed", 8.15, 0, 4, 4), R("nook", 0, 4, 0.2, 0.2)]);
ok(op.length === 1 && op[0].a === "kit" && op[0].b === "din", "kitchen and dining open plan; the bedroom behind a wall gap isn't");
ok(Math.abs(op[0].edges[0][0][1] - op[0].edges[0][1][1]) === 4, "the shared stretch is the whole 4 m edge");
// what a sensor sees stops at walls: a sensor in the kitchen sees the dining room (open plan, edges touch)
// but not the bedroom behind a wall gap, even within range
{
  const rooms = [R("kit", 0, 0, 4, 4), R("din", 4, 0, 4, 4), R("bed", 0, 4.15, 8, 4)];
  const cov = coveredRooms({ x: 3.8, y: 3.8, radius: 5, cone: 360 }, rooms);
  ok(cov.includes("kit") && cov.includes("din"), "sees its room and the open-plan room: " + cov);
  ok(!cov.includes("bed"), "not through the wall into the bedroom: " + cov);
  // open plan carries on, room to room: kitchen - dining - lounge
  const chain = [...rooms, R("lng", 8, 0, 4, 4)];
  ok(coveredRooms({ x: 7.5, y: 2, radius: 6, cone: 360 }, chain).includes("lng"), "through the dining room into the lounge (no walls)");
  // a sensor on the wall line (in the gap) belongs to the nearest room
  const onWall = coveredRooms({ x: 2, y: 4.07, radius: 3, cone: 90, dir: 90 }, rooms);
  ok(onWall.includes("bed") && !onWall.includes("kit"), "on the wall, facing the bedroom: the bedroom only: " + onWall);
  // outside every room: not limited
  ok(coveredRooms({ x: -3, y: 2, radius: 5, cone: 360 }, rooms).includes("kit"), "a sensor outside every room isn't limited");
  const g = openPlanGroups(chain);
  ok(g.get("kit").has("lng") && !g.get("kit").has("bed"), "open-plan groups");
  ok(spaceAt([1, 1], chain).home === "kit", "the room it's in");
}
console.log(`ok   geom.test.mjs (${n} checks)`);
