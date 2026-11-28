// The one place where the web pages talk to the driver.
//
// The pages are files in the main driver's www folder:
//   settings.html, history.html  - Composer Pro tabs (driver.xml <tabs>)
//   history.html, dashboard.html, log.html - touchscreens, through the companion drivers
// Every request becomes UIRequest("IO_API", { METHOD, PATH, BODY }) in driver.lua, which
// returns a JSON string { status, data }.
//
// Composer Pro opens the pages from the controller's web server as
//   https://<controller>/driver/intelligent_occupancy/settings.html?apihost=<ip>&driverid=<id>&apitoken=<JWT>
// so the page uses the controller's REST API (the one pyControl4 uses):
//   POST /api/v1/items/<driverid>/commands   { async: true, command: "IO_API", tParams: {...} }
//   GET  /api/v1/items/<driverid>/variables?varnames=IO_API_REPLY
// The driver answers in the hidden IO_API_REPLY variable, a piece at a time
// ("<id>|<offset>|<total>|<length>|<text>", see drivers/intelligent_occupancy/lib/pagelink.lua).

import { params } from "./params.js";
import { BRAND } from "./brand.js";

const DEVICE_ID = params.get("driverid") || params.get("device") || "";

// 1. A host page or wrapper can install its own transport: window.IOBridge(method, path, body) -> Promise<string|{status,data}>
function customTransport() {
  return typeof window.IOBridge === "function" ? window.IOBridge : null;
}

// 2. Control4 REST API (Composer tabs; touchscreen web views that pass the same parameters)
// Each page load picks one of 8 reply variables, so a Dashboard polling every 3 s doesn't overwrite
// the Settings page's replies. Failed requests are retried; access refusals are not.
const SLOT = 1 + Math.floor(Math.random() * 8);
const REPLY_VAR = `IO_API_REPLY_${SLOT}`;
const sleep = ms => new Promise(r => setTimeout(r, ms));
let pieceSize = 6000;
let queue = Promise.resolve();
// long transfers (backups) report progress: window event "io-progress" { phase: "upload"|"download", done, total }
function progress(phase, done, total) { try { window.dispatchEvent(new CustomEvent("io-progress", { detail: { phase, done, total } })); } catch (e) {} }
export const errorLog = [];   // recent failures, shown in the Page diagnostics report
function note(msg) { errorLog.push(`${new Date().toISOString()} ${msg}`); if (errorLog.length > 20) errorLog.shift(); }
class Fatal extends Error {}

function control4Transport() {
  const host = params.get("apihost"), id = params.get("driverid") || params.get("device"), token = params.get("apitoken");
  if (!host || !id || !token) return null;
  const base = location.host === host ? "" : `${location.protocol === "http:" ? "http" : "https"}://${host}`;
  const headers = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };

  // each REST call is retried on its own, so one failed call doesn't restart a many-piece reply
  async function command(name, tParams) {
    for (let i = 1; ; i++) {
      try {
        const res = await fetch(`${base}/api/v1/items/${id}/commands`, { method: "POST", headers, body: JSON.stringify({ async: true, command: name, tParams: { ...tParams, SLOT: String(SLOT) } }) });
        if (res.status === 401 || res.status === 403) throw new Fatal("Control4 refused the request (the page's access token may have expired). Close and reopen the tab.");
        if (!res.ok) throw new Error(`Control4 returned ${res.status} for the command.`);
        return;
      } catch (e) {
        if (e instanceof Fatal || i >= 5) throw e;
        note(`${name}: ${e.message} (retrying)`);
        await sleep(150 * i);
      }
    }
  }
  async function readReply() {
    const res = await fetch(`${base}/api/v1/items/${id}/variables?varnames=${REPLY_VAR}`, { headers, cache: "no-store" });
    if (res.status === 401 || res.status === 403) throw new Fatal("Control4 refused the request (the page's access token may have expired). Close and reopen the tab.");
    if (!res.ok) throw new Error(`Control4 returned ${res.status} reading the reply.`);
    const list = await res.json();
    const v = (Array.isArray(list) ? list : [list]).find(x => x && (x.varName === REPLY_VAR || x.name === REPLY_VAR));
    return v ? String(v.value ?? "") : "";
  }
  // wait for "<rid>|<offset>|..." in the reply variable; ask again every ~3 s
  async function waitPiece(rid, offset, resend) {
    const deadline = Date.now() + 20000;
    let delay = 100, last = Date.now();
    while (Date.now() < deadline) {
      await sleep(delay); delay = Math.min(400, delay + 50);
      let v;
      try { v = await readReply(); } catch (e) { if (e instanceof Fatal) throw e; note("read: " + e.message); continue; }
      const m = /^([^|]*)\|(\d+)\|(\d+)\|(\d+)\|/.exec(v);
      if (m && m[1] === rid && Number(m[2]) === offset) return { total: Number(m[3]), len: Number(m[4]), text: v.slice(m[0].length) };
      if (m && m[1] === rid && Number(m[3]) === 0) throw new Error("The driver no longer had the reply.");
      if (Date.now() - last > 3000 && resend) { last = Date.now(); note(`no reply yet for ${rid}@${offset}, asking again`); await resend(); }
    }
    throw new Error("The driver didn't answer in time.");
  }
  // A large body (a backup) goes up in pieces first; the request then names the upload. If the driver
  // missed a piece it answers 409 { resend_from } and the pieces from there are sent again.
  const UP = 4000;
  async function upload(rid, body, from) {
    for (let off = from; off < body.length; off += UP) {
      await command("IO_API_UPLOAD", { ID: rid, OFFSET: String(off), DATA: body.slice(off, off + UP) });
      progress("upload", Math.min(body.length, off + UP), body.length);
    }
  }
  // send the request (naming the upload, when there is one) and read the whole reply, piece by piece
  async function ask(rid, method, path, body, uploadId) {
    const send = () => command("IO_API", uploadId
      ? { ID: rid, METHOD: method, PATH: path, BODY: "", UPLOAD: uploadId, TOTAL: String(body.length), SIZE: String(pieceSize) }
      : { ID: rid, METHOD: method, PATH: path, BODY: body || "", SIZE: String(pieceSize) });
    await send();
    let text = "", offset = 0;
    let p = await waitPiece(rid, 0, send);
    for (;;) {
      if (p.text.length !== p.len) {               // value was cut short: ask again with smaller pieces
        pieceSize = Math.max(200, Math.floor(Math.min(pieceSize, p.text.length || pieceSize) / 2));
        const more = () => command("IO_API_PART", { ID: rid, OFFSET: String(offset), SIZE: String(pieceSize) });
        await more(); p = await waitPiece(rid, offset, more); continue;
      }
      text += p.text; offset += p.len;
      if (p.total > 20000) progress("download", offset, p.total);
      if (offset >= p.total) break;
      const more = () => command("IO_API_PART", { ID: rid, OFFSET: String(offset), SIZE: String(pieceSize) });
      await more(); p = await waitPiece(rid, offset, more);
    }
    return JSON.parse(text);
  }
  const newId = () => String(Date.now() % 1e9) + Math.floor(Math.random() * 1000);
  async function once(method, path, body) {
    let uploadId = null;
    if (body && body.length > UP) { uploadId = newId(); await upload(uploadId, body, 0); }
    let r = await ask(newId(), method, path, body, uploadId);
    // the driver missed an upload piece: send again from there (twice at most), then ask again with a new reply id
    for (let i = 0; uploadId && i < 2 && r && r.status === 409 && r.data && typeof r.data.resend_from === "number"; i++) {
      note(`upload incomplete, resending from ${r.data.resend_from}`);
      await upload(uploadId, body, r.data.resend_from - (r.data.resend_from % UP));
      r = await ask(newId(), method, path, body, uploadId);
    }
    if (r && r.status === 503) throw new Error((r.data && r.data.error) || "The driver is busy");
    return r;
  }
  async function run(method, path, body) {
    let lastErr;
    for (let attempt = 1; attempt <= 4; attempt++) {
      try { return await once(method, path, body); }
      catch (e) {
        if (e instanceof Fatal) throw e;
        lastErr = e; note(`${method} ${path} attempt ${attempt}: ${e.message}`);
        await sleep(400 * attempt);
      }
    }
    throw new Error(`${lastErr.message} (tried 4 times)`);
  }
  // one request at a time per page
  return (method, path, body) => { const r = queue.then(() => run(method, path, body)); queue = r.catch(() => {}); return r; };
}

// 3. Plain HTTP from the driver itself: touchscreens and the Control4 app open the dashboard at
//    http://<controller>:<Dashboard Web Port>/dashboard.html, which answers /api/* on the same address.
//    The driver marks the pages it serves (window.__IO_HTTP), so a copy of the page opened from the
//    controller's own web server never sends /api/* there. Also the development server with ?dev=1.
function httpTransport() {
  if (!/^https?:$/.test(location.protocol)) return null;
  if (!window.__IO_HTTP && params.get("dev") !== "1") return null;
  return async (method, path, body) => {
    const res = await fetch(path, { method, body: body || undefined, headers: body ? { "Content-Type": "application/json" } : {} });
    const data = await res.json().catch(() => undefined);
    if (data === undefined || data === null) return { status: res.ok ? 502 : res.status, data: { error: `No reply from the ${BRAND.name} driver (HTTP ${res.status})` } };
    return { status: res.status, data };
  };
}

// 4. Navigator web views (Remote Access = Yes: touchscreens and the Control4 app, at home and away). The buttons
//    open controller://driver/intelligent_occupancy/<page>.html, and Navigator gives the page a global C4 object:
//      C4.subscribeToDataToUi(true)                                              once, to receive replies
//      C4.sendCommand("IO_API", '{"DATA":"<base64 JSON>"}', false, false)   to this page's button driver
//    The JSON holds the same fields as in 2 (ID, METHOD, PATH, BODY, SIZE / OFFSET). The button driver relays it
//    to the main driver (the Dashboard button answers /api/view itself), and the reply comes back through
//      window.onDataToUi('{"devicecommand":{"params":{"param":[{"name":"PIECE","value":{"static":"<base64>"}}]}}}')
//    with the same "id|offset|total|length|text" pieces. Every page of that button gets every reply, so pieces
//    are matched by request id. Requests this way have the touchscreen dashboard's limits, as on the web port.
//    Confirmed on a controller in the Energy Dashboard driver 0.1.139 (same method as Control4 web view drivers).
let navAnswered = false;
function navigatorTransport() {
  if (typeof C4 === "undefined" || !C4 || typeof C4.sendCommand !== "function") return null;
  let size = 4000, navQueue = Promise.resolve();
  const waiters = {};
  const b64 = str => btoa(unescape(encodeURIComponent(str)));
  const paramList = d => {   // the <param> list as Navigator hands it over: an array, an object of them, or one
    const p = d && d.devicecommand && d.devicecommand.params && d.devicecommand.params.param;
    if (!p) return [];
    if (Array.isArray(p)) return p;
    if (p.name) return [p];
    return Object.values(p);
  };
  const before = window.onDataToUi;
  window.onDataToUi = e => {
    let d;
    try { d = typeof e === "string" ? JSON.parse(e) : e; } catch (x) { note("onDataToUi: " + x.message); }
    for (const p of paramList(d)) {
      if (!p || p.name !== "PIECE") continue;
      const v = p.value && typeof p.value === "object" ? p.value.static : p.value;
      let text;
      try { text = atob(String(v || "")); } catch (x) { note("PIECE: " + x.message); continue; }
      const m = /^([^|]*)\|(\d+)\|(\d+)\|(\d+)\|/.exec(text);
      if (!m || !waiters[m[1]]) continue;   // another page's reply
      navAnswered = true;
      waiters[m[1]]({ offset: Number(m[2]), total: Number(m[3]), len: Number(m[4]), text: text.slice(m[0].length) });
    }
    if (typeof before === "function") { try { before(e); } catch (x) {} }
  };
  try { C4.subscribeToDataToUi(true); } catch (x) { note("subscribeToDataToUi: " + x.message); }
  const command = (name, p) => C4.sendCommand(name, JSON.stringify({ DATA: b64(JSON.stringify(p)) }), false, false);
  // wait for the piece at offset; ask again every 3 s, give up after 15 s
  const waitPiece = (rid, offset, resend) => new Promise((ok, fail) => {
    let tries = 0, t;
    const arm = () => { t = setTimeout(() => {
      if (++tries >= 5) { delete waiters[rid]; fail(new Error("The driver didn't answer in time.")); return; }
      note(`no reply yet for ${rid}@${offset}, asking again`); resend(); arm();
    }, 3000); };
    waiters[rid] = pc => {
      if (pc.total === 0) { clearTimeout(t); delete waiters[rid]; fail(new Error("The driver no longer had the reply.")); return; }
      if (pc.offset !== offset) return;
      clearTimeout(t); delete waiters[rid]; ok(pc);
    };
    arm();
  });
  async function ask(method, path, body) {
    const rid = String(Date.now() % 1e9) + Math.floor(Math.random() * 1000);
    // VIEW / BTN: which page this is and the button it belongs to (?view= and ?v= on its address), so the driver
    // can tell a Floorplan button's page even when the request doesn't come through that button
    const send = () => command("IO_API", { ID: rid, METHOD: method, PATH: path, BODY: body || "", SIZE: String(size), VIEW: params.get("view") || "", BTN: params.get("v") || "" });
    let text = "", offset = 0;
    const more = () => command("IO_API_PART", { ID: rid, OFFSET: String(offset), SIZE: String(size) });
    let w = waitPiece(rid, 0, send); send();
    let p = await w;
    for (;;) {
      if (p.text.length !== p.len) {               // cut short on the way: ask again in smaller pieces
        size = Math.max(200, Math.floor(Math.min(size, p.text.length || size) / 2));
        w = waitPiece(rid, offset, more); more(); p = await w; continue;
      }
      text += p.text; offset += p.len;
      if (offset >= p.total) break;
      w = waitPiece(rid, offset, more); more(); p = await w;
    }
    return JSON.parse(text);
  }
  async function run(method, path, body) {
    let lastErr;
    for (let attempt = 1; attempt <= 2; attempt++) {
      try { return await ask(method, path, body); }
      catch (e) {
        lastErr = e; note(`${method} ${path} attempt ${attempt}: ${e.message}`);
        // never answered, opened from the controller's address (a touchscreen): move to the web port, as before
        if (!navAnswered && params.get("webport") && moveToDriverPage()) return new Promise(() => {});
        await sleep(400);
      }
    }
    throw lastErr;
  }
  return (method, path, body) => { const r = navQueue.then(() => run(method, path, body)); navQueue = r.catch(() => {}); return r; };
}

// 5. A touchscreen that opens the button's fallback address (controller://driver/intelligent_occupancy/dashboard.html,
//    which it loads as https://<controller>/driver/intelligent_occupancy/dashboard.html) gets no API token. The page
//    knows the controller's name from its own address, so it moves to the driver's plain-HTTP page.
//    (A controller:// page in the phone app has no host name, so it can't do this.)
function moveToDriverPage() {
  if (!/^https?:$/.test(location.protocol) || window.__IO_HTTP) return false;
  const page = (location.pathname.match(/\/(live|setup)\.html$/) || [])[1];
  if (!page || !location.hostname) return false;
  const port = Number(params.get("webport")) || 14741;   // the driver's default Dashboard Web Port
  if (location.protocol === "http:" && Number(location.port) === port) return false;
  const q = new URLSearchParams(location.search); q.delete("webport");
  const qs = q.toString();
  location.replace(`http://${location.hostname}:${port}/${page}.html${qs ? "?" + qs : ""}${location.hash}`);
  return true;
}

const transport = customTransport() || control4Transport() || httpTransport() || navigatorTransport();
const moving = !transport && moveToDriverPage();
// which way this page reaches the driver (for the Page diagnostics report)
export const bridgeMode = customTransport() ? "custom" : (transport && params.get("apitoken") ? "composer" : (window.__IO_HTTP || params.get("dev") === "1" ? "web port" : (transport ? "navigator" : (moving ? "moving to the web port" : "none"))));
export function navigatorAnswered() { return navAnswered; }

export class BridgeError extends Error {}

export async function request(method, path, body) {
  if (!transport && moving) return new Promise(() => {});   // leaving for the driver's page
  if (!transport) throw new BridgeError(location.protocol === "controller:"
    ? `This page couldn't reach the ${BRAND.mainLabel}. Set Main Driver on this button, check Remote Access is Yes in the ${BRAND.mainLabel}, then refresh Navigator.`
    : "This page can only be used inside Control4. Open it from the driver's Dashboard, Settings or History tab in Composer Pro.");
  let r = await transport(method, path, body, DEVICE_ID);
  if (typeof r === "string") r = JSON.parse(r);
  return r || { status: 500, data: { error: "No reply from the driver" } };
}
