// Shared fetch helpers for the pages served by the driver.
import { params } from "./params.js";
import { request } from "./bridge.js";
export { params };

export class ApiError extends Error {
  constructor(status, body) { super((body && (body.error || (body.errors || []).join("; "))) || `Error ${status}`); this.status = status; this.body = body; }
}

// Neutral grey loading screen (in the page template) until the first reply from the driver, so a
// page never flashes the wrong light/dark mode before the saved choice arrives.
export function bootDone() {
  const b = document.getElementById("boot");
  if (b && !b.classList.contains("gone")) { b.classList.add("gone"); setTimeout(() => b.remove(), 300); }
}
setTimeout(bootDone, 12000);   // never leave it up if the driver doesn't answer

export async function api(path, { method = "GET", body } = {}) {
  try {
    const r = await request(method, path, body === undefined ? "" : JSON.stringify(body));
    if (r.status >= 400) throw new ApiError(r.status, r.data);
    return r.data;
  } finally {
    setTimeout(bootDone, 0);   // after the page has applied the saved theme from this reply
  }
}

// Theme: the viewer's own choice (remembered in this browser) wins over ?theme= from the page
// address. With neither, pages are dark (the default on every driver), whatever the device's setting.
const THEME_KEY = "io-theme";
const DEFAULT_THEME = "dark";
function storedTheme() { try { return localStorage.getItem(THEME_KEY); } catch (e) { return null; } }
export function applyTheme() {
  // Night glass is the pages' look (web/shared/glass.css); ?look=flat on the address turns it off
  if (params.get("look") !== "flat") document.documentElement.setAttribute("data-look", "night");
  // Touchscreens and the app (anything but a Composer tab, which has its apitoken): no frosting. Their web views
  // draw backdrop-filter blur with coloured streaks, so panels get a more solid tint instead (glass.css)
  if (!params.get("apitoken") && params.get("blur") !== "1") document.documentElement.setAttribute("data-noblur", "");
  const s = storedTheme() || params.get("theme");
  document.documentElement.setAttribute("data-theme", s === "light" || s === "dark" ? s : DEFAULT_THEME);
}
// true when the viewer or the page address picked a theme (not just the dark default)
export function themeChosen() { const s = storedTheme() || params.get("theme"); return s === "light" || s === "dark"; }
export function currentTheme() {
  const t = document.documentElement.getAttribute("data-theme");
  return t === "light" || t === "dark" ? t : DEFAULT_THEME;
}
// The toggle saves the choice in the driver too, because the Composer tab's browser doesn't keep
// page storage between visits. Pages apply the driver's choice when their first reply arrives.
let chosenHere = false;
export function setTheme(t) {
  chosenHere = true;
  document.documentElement.setAttribute("data-theme", t);
  try { localStorage.setItem(THEME_KEY, t); } catch (e) {}
  api("/api/prefs", { method: "PUT", body: { theme: t } }).catch(() => {});
  window.dispatchEvent(new Event("io-theme"));
}
// Size of everything on the page, from the driver's Touchscreen page size (%); ?zoom= on the URL wins for one screen.
// CSS zoom scales text, controls and spacing together; --zoom lets full-height layouts undo it for the screen height.
export function applyZoom(pct) {
  const q = Number(params.get("zoom"));
  let z = (q >= 50 && q <= 200 ? q : Number(pct) || 100) / 100;
  z = Math.min(1.3, Math.max(0.5, z));
  const el = document.documentElement;
  if (el.style.getPropertyValue("--zoom") === String(z)) return;
  el.style.setProperty("--zoom", String(z));
  el.style.zoom = z === 1 ? "" : String(z);
}
export function applyDriverTheme(ui) {
  const t = ui && ui.theme;
  if (chosenHere || (t !== "light" && t !== "dark")) return;
  if (document.documentElement.getAttribute("data-theme") === t) return;
  document.documentElement.setAttribute("data-theme", t);
  try { localStorage.setItem(THEME_KEY, t); } catch (e) {}
  window.dispatchEvent(new Event("io-theme"));
}

export const fmt = (v, dp = 2) => (v === null || v === undefined || v === false || Number.isNaN(v)) ? "–" : Number(v).toFixed(dp);
export const hm = t => { const d = new Date(t * 1000); return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`; };
export const minToTime = m => `${String(Math.floor((m % 1440) / 60)).padStart(2, "0")}:${String(m % 60).padStart(2, "0")}`;
export const timeToMin = s => { const [h, m] = String(s).split(":").map(Number); return (h || 0) * 60 + (m || 0); };

export function download(name, text, type = "application/json") {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([text], { type }));
  a.download = name;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}

// The version of the driver this page was built with. Composer's tab browser can keep showing an
// old copy of a page after the driver is updated; when the driver reports another version the page
// reloads itself once with ?pv=<version> (a new address, so not from the cache). If that copy is
// still old, it returns true so the page can say so.
export const PAGE_VERSION = typeof __PAGE_VERSION__ !== "undefined" ? __PAGE_VERSION__ : "dev";
export function pageOutOfDate(driverVersion) {
  if (!driverVersion || PAGE_VERSION === "dev" || driverVersion === PAGE_VERSION) return false;
  try {
    const u = new URL(location.href);
    if (u.searchParams.get("pv") !== driverVersion) { u.searchParams.set("pv", driverVersion); location.replace(u.toString()); }
  } catch (e) { /* no URL support: just report it */ }
  return true;
}
