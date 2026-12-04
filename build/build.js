// Builds dist/intelligent_occupancy.c4z: driver.lua + lib, driver.xml, the Setup page and the documentation.
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const esbuild = require("esbuild");
const { mainDriver, FOLDER, controlDriver, CONTROL_FOLDER, planDriver, PLAN_FOLDER, feedbackDriver, FEEDBACK_FOLDER, FEEDBACK_STATES } = require("./driverxml");

const root = path.resolve(__dirname, "..");
const dist = path.join(root, "dist");
const pkg = require(path.join(root, "package.json"));
function c4date(d) {
  const p = n => String(n).padStart(2, "0");
  const h = d.getHours(), h12 = h % 12 || 12;
  return `${p(d.getMonth() + 1)}/${p(d.getDate())}/${d.getFullYear()} ${p(h12)}:${p(d.getMinutes())} ${h < 12 ? "AM" : "PM"}`;
}
// driver.xml <version>: major x 100000 + minor x 1000 + patch (0.1.0 -> 1000, 0.1.108 -> 1108)
const VERSION_NUM = (() => {
  const [maj, min, pat] = pkg.version.split(".").map(Number);
  if (![maj, min, pat].every(Number.isInteger) || min > 99 || pat > 999) throw new Error(`version ${pkg.version}: want major.minor.patch, minor up to 99, patch up to 999`);
  return maj * 100000 + min * 1000 + pat;
})();
const meta = { version: VERSION_NUM, versionLabel: pkg.version, date: c4date(new Date()),
  copyright: `Copyright ${new Date().getFullYear()} MechNizm Creative Studios`, creator: "MechNizm Creative Studios" };

async function buildPage(name, title) {
  const res = await esbuild.build({
    entryPoints: [path.join(root, "web", name, "main.jsx")], bundle: true, minify: true, write: false, outdir: "out",
    format: "iife", target: ["chrome80", "safari13"], loader: { ".svg": "dataurl", ".png": "dataurl" }, jsx: "automatic",
    define: { "process.env.NODE_ENV": '"production"', __PAGE_VERSION__: JSON.stringify(pkg.version) }, legalComments: "none", logLevel: "warning",
  });
  const js = res.outputFiles.find(f => f.path.endsWith(".js")).text.replace(/<\/script/gi, "<\\/script");
  const cssFile = res.outputFiles.find(f => f.path.endsWith(".css"));
  // neutral grey loading screen until the first reply, so the page never flashes the wrong theme (CLAUDE.md 8)
  return `<!doctype html><html lang="en" data-theme="dark"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>${title}</title><style>${cssFile ? cssFile.text : ""}
#boot{position:fixed;inset:0;z-index:100;display:grid;place-items:center;background:#6c757d;color:#f1f3f5;font:500 16px system-ui,-apple-system,"Segoe UI",sans-serif;transition:opacity .25s}
#boot.gone{opacity:0;pointer-events:none}</style></head><body><div id="boot" role="status">Loading…</div><div id="root"></div><script>${js}</script></body></html>`;
}

const rmrf = p => fs.rmSync(p, { recursive: true, force: true });
const write = (dst, data) => { fs.mkdirSync(path.dirname(dst), { recursive: true }); fs.writeFileSync(dst, data); };
const copy = (src, dst) => { fs.mkdirSync(path.dirname(dst), { recursive: true }); fs.copyFileSync(src, dst); };

function mdToHtml(md) {
  const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
  const inline = s => esc(s).replace(/`([^`]+)`/g, "<code>$1</code>").replace(/\*\*([^*]+)\*\*/g, "<b>$1</b>");
  const out = []; let list = false; let table = false;
  const cells = l => l.trim().replace(/^\||\|$/g, "").split("|").map(c => inline(c.trim()));
  for (const line of md.split("\n")) {
    if (/^\s*\|/.test(line)) {
      if (list) { out.push(`</${list}>`); list = false; }
      if (!table) { table = true; out.push("<table><thead><tr>" + cells(line).map(c => `<th>${c}</th>`).join("") + "</tr></thead><tbody>"); continue; }
      if (/^\s*\|[\s:|-]+\|\s*$/.test(line)) continue;
      out.push("<tr>" + cells(line).map(c => `<td>${c}</td>`).join("") + "</tr>"); continue;
    }
    if (table) { out.push("</tbody></table>"); table = false; }
    const li = line.match(/^\s*- (.*)$/), ol = line.match(/^\d+\. (.*)$/);
    if (li || ol) {
      const kind = li ? "ul" : "ol";
      if (list && list !== kind) { out.push(`</${list}>`); list = false; }
      if (!list) { out.push(`<${kind}>`); list = kind; }
      out.push("<li>" + inline((li || ol)[1]) + "</li>"); continue;
    }
    if (list) { out.push(`</${list}>`); list = false; }
    const h = line.match(/^(#{1,3}) (.*)$/);
    if (h) out.push(`<h${h[1].length}>${inline(h[2])}</h${h[1].length}>`);
    else if (line.trim()) out.push("<p>" + inline(line) + "</p>");
  }
  if (list) out.push(`</${list}>`);
  if (table) out.push("</tbody></table>");
  return out.join("\n");
}
function docHtml(title, md) {
  const logo = "data:image/png;base64," + fs.readFileSync(path.join(__dirname, "assets", "logo-web.png")).toString("base64");
  return `<!doctype html><html><head><meta charset="utf-8"><title>${title}</title><style>body{font:15px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif;max-width:860px;margin:24px auto;padding:0 16px}code{background:#eef;padding:1px 4px}h1,h2,h3{line-height:1.2}table{border-collapse:collapse;margin:10px 0;width:100%;font-size:14px}th,td{border:1px solid #d5dbe0;padding:6px 8px;text-align:left;vertical-align:top}th{background:#f2f5f7}li{margin:3px 0}</style></head><body><img src="${logo}" alt="" width="40" height="40">${mdToHtml(md)}</body></html>`;
}

// .c4z: driver.xml first, then driver.lua, then the rest; files only, no folder entries (CLAUDE.md 2)
function zipDir(dir, out) {
  rmrf(out);
  execFileSync("zip", ["-X", "-D", "-q", out, "driver.xml", "driver.lua"], { cwd: dir });
  execFileSync("zip", ["-r", "-X", "-D", "-q", out, ".", "-x", "driver.xml", "driver.lua"], { cwd: dir });
}

(async () => {
  rmrf(dist);
  const d = path.join(dist, FOLDER);
  // one version everywhere: package.json -> driver.xml, the Driver Version property and DRIVER_VERSION
  const lua = fs.readFileSync(path.join(root, "drivers/main/driver.lua"), "utf8");
  const stamped = lua.replace(/^DRIVER_VERSION = ".*"$/m, `DRIVER_VERSION = "${pkg.version}"`);
  if (stamped === lua && !lua.includes(`DRIVER_VERSION = "${pkg.version}"`)) throw new Error("driver.lua has no DRIVER_VERSION line");
  write(path.join(d, "driver.lua"), stamped);
  for (const f of fs.readdirSync(path.join(root, "drivers/main/lib"))) copy(path.join(root, "drivers/main/lib", f), path.join(d, "lib", f));
  const xml = mainDriver(meta);
  if (/[^\x00-\x7f]/.test(xml)) throw new Error("driver.xml must be ASCII");
  write(path.join(d, "driver.xml"), xml);
  const setup = await buildPage("setup", "Intelligent Occupancy");
  write(path.join(d, "www/setup.html"), setup);
  const insights = await buildPage("insights", "Intelligent Occupancy: Insights");
  write(path.join(d, "www/insights.html"), insights);
  // the Control page: shown by the companion button (and the Setup tab's Control section uses the same API)
  const control = await buildPage("control", "Intelligent Occupancy: Control");
  write(path.join(d, "www/control.html"), control);
  write(path.join(dist, "pages/control.html"), control);
  write(path.join(dist, "pages/insights.html"), insights);
  // the Feedback page (the Feedback tab, and the Feedback button's page)
  const feedback = await buildPage("feedback", "Intelligent Occupancy: Feedback");
  write(path.join(d, "www/feedback.html"), feedback);
  write(path.join(dist, "pages/feedback.html"), feedback);
  // the Floorplan tab: opens the Setup page as the locked plan, passing on what Composer puts on the tab's address
  // (?apihost=&driverid=&apitoken=), so the view can't go on the tab's address itself
  write(path.join(d, "www/floorplan.html"), `<!doctype html><html lang="en" data-theme="dark"><head><meta charset="utf-8"><title>Intelligent Occupancy: Floorplan</title>
<style>html,body{margin:0;height:100%;background:#6c757d}</style></head><body><script>
var q=location.search.slice(1);location.replace("setup.html?view=plan"+(q?"&"+q:"")+location.hash);
</script></body></html>`);
  write(path.join(d, "www/documentation.html"), docHtml("Intelligent Occupancy", fs.readFileSync(path.join(root, "docs/driver.md"), "utf8")));
  const icons = path.join(__dirname, "assets", "icons");
  copy(path.join(icons, "device_sm.png"), path.join(d, "www/icons/device_sm.png"));
  copy(path.join(icons, "device_lg.png"), path.join(d, "www/icons/device_lg.png"));
  for (const n of [70, 90, 300, 512, 1024]) copy(path.join(icons, `experience_${n}.png`), path.join(d, `www/icons/device/experience_${n}.png`));
  zipDir(d, path.join(dist, FOLDER + ".c4z"));
  write(path.join(dist, "pages/setup.html"), setup);

  // the companion Navigator button driver
  const cd = path.join(dist, CONTROL_FOLDER);
  const clua = fs.readFileSync(path.join(root, "drivers/control/driver.lua"), "utf8");
  const cstamped = clua.replace(/^DRIVER_VERSION = ".*"$/m, `DRIVER_VERSION = "${pkg.version}"`);
  if (cstamped === clua && !clua.includes(`DRIVER_VERSION = "${pkg.version}"`)) throw new Error("control driver.lua has no DRIVER_VERSION line");
  write(path.join(cd, "driver.lua"), cstamped);
  const cxml = controlDriver(meta);
  if (/[^\x00-\x7f]/.test(cxml)) throw new Error("control driver.xml must be ASCII");
  write(path.join(cd, "driver.xml"), cxml);
  write(path.join(cd, "www/documentation.html"), docHtml("Intelligent Occupancy Control", fs.readFileSync(path.join(root, "docs/control.md"), "utf8")));
  const cicons = path.join(icons, "control");
  copy(path.join(cicons, "device_sm.png"), path.join(cd, "www/icons/device_sm.png"));
  copy(path.join(cicons, "device_lg.png"), path.join(cd, "www/icons/device_lg.png"));
  for (const st of ["enabled", "disabled", "partial", "offline"]) for (const n of [70, 90, 300, 512, 1024]) { copy(path.join(cicons, `${st}_${n}.png`), path.join(cd, `www/icons/device/${st}_${n}.png`)); copy(path.join(cicons, `ring_${st}_${n}.png`), path.join(cd, `www/icons/device/ring_${st}_${n}.png`)); }
  zipDir(cd, path.join(dist, CONTROL_FOLDER + ".c4z"));
  console.log(`${CONTROL_FOLDER}.c4z  ${(fs.statSync(path.join(dist, CONTROL_FOLDER + ".c4z")).size / 1024).toFixed(0)} KB`);

  // the companion Floorplan button: the same button driver.lua, as the "plan" kind
  const pd = path.join(dist, PLAN_FOLDER);
  const plua = cstamped.replace(/^VIEW_KIND = ".*"$/m, 'VIEW_KIND = "plan"')
    .replace("Intelligent Occupancy Control - Control4 DriverWorks driver (companion Navigator button)", "Intelligent Occupancy Floorplan - Control4 DriverWorks driver (companion Navigator button)");
  if (!/^VIEW_KIND = "plan"$/m.test(plua)) throw new Error("button driver.lua has no VIEW_KIND line");
  write(path.join(pd, "driver.lua"), plua);
  const pxml = planDriver(meta);
  if (/[^\x00-\x7f]/.test(pxml)) throw new Error("floorplan driver.xml must be ASCII");
  write(path.join(pd, "driver.xml"), pxml);
  write(path.join(pd, "www/documentation.html"), docHtml("Intelligent Occupancy Floorplan", fs.readFileSync(path.join(root, "docs/floorplan.md"), "utf8")));
  const picons = path.join(icons, "plan");
  copy(path.join(picons, "device_sm.png"), path.join(pd, "www/icons/device_sm.png"));
  copy(path.join(picons, "device_lg.png"), path.join(pd, "www/icons/device_lg.png"));
  for (const st of ["plan", "offline"]) for (const n of [70, 90, 300, 512, 1024]) copy(path.join(picons, `${st}_${n}.png`), path.join(pd, `www/icons/device/${st}_${n}.png`));
  zipDir(pd, path.join(dist, PLAN_FOLDER + ".c4z"));
  console.log(`${PLAN_FOLDER}.c4z  ${(fs.statSync(path.join(dist, PLAN_FOLDER + ".c4z")).size / 1024).toFixed(0)} KB`);
  // the companion Feedback button: the same button driver.lua, as the "feedback" kind
  const fd = path.join(dist, FEEDBACK_FOLDER);
  const flua = cstamped.replace(/^VIEW_KIND = ".*"$/m, 'VIEW_KIND = "feedback"')
    .replace("Intelligent Occupancy Control - Control4 DriverWorks driver (companion Navigator button)", "Intelligent Occupancy Feedback - Control4 DriverWorks driver (companion Navigator button)");
  if (!/^VIEW_KIND = "feedback"$/m.test(flua)) throw new Error("button driver.lua has no VIEW_KIND line");
  write(path.join(fd, "driver.lua"), flua);
  const fxml = feedbackDriver(meta);
  if (/[^\x00-\x7f]/.test(fxml)) throw new Error("feedback driver.xml must be ASCII");
  write(path.join(fd, "driver.xml"), fxml);
  write(path.join(fd, "www/documentation.html"), docHtml("Intelligent Occupancy Feedback", fs.readFileSync(path.join(root, "docs/feedback.md"), "utf8")));
  const ficons = path.join(icons, "feedback");
  copy(path.join(ficons, "device_sm.png"), path.join(fd, "www/icons/device_sm.png"));
  copy(path.join(ficons, "device_lg.png"), path.join(fd, "www/icons/device_lg.png"));
  for (const st of FEEDBACK_STATES) for (const n of [70, 90, 300, 512, 1024]) copy(path.join(ficons, `${st}_${n}.png`), path.join(fd, `www/icons/device/${st}_${n}.png`));
  zipDir(fd, path.join(dist, FEEDBACK_FOLDER + ".c4z"));
  console.log(`${FEEDBACK_FOLDER}.c4z  ${(fs.statSync(path.join(dist, FEEDBACK_FOLDER + ".c4z")).size / 1024).toFixed(0)} KB`);
  console.log(`${FOLDER}.c4z  ${(fs.statSync(path.join(dist, FOLDER + ".c4z")).size / 1024).toFixed(0)} KB  (v${pkg.version}, driver.xml version ${VERSION_NUM})`);
  console.log(`page setup.html  ${(Buffer.byteLength(setup) / 1024).toFixed(0)} KB, insights.html ${(Buffer.byteLength(insights) / 1024).toFixed(0)} KB`);
})().catch(e => { console.error(e); process.exit(1); });
