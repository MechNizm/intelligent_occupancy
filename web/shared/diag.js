// Collects what the hosting environment (Composer Pro tab, touchscreen web view) provides, so the
// page-to-driver call can be wired into bridge.js. Nothing is sent anywhere; the installer copies it.
import { errorLog, bridgeMode, navigatorAnswered } from "./bridge.js";
const messages = [];
function recordMessage(source) {
  return e => {
    let d = e && e.data;
    try { d = typeof d === "string" ? d : JSON.stringify(d); } catch (x) { d = String(d); }
    messages.push({ source, origin: e && e.origin, data: String(d).slice(0, 500) });
  };
}
try { window.addEventListener("message", recordMessage("window")); } catch (e) {}
try { if (window.chrome && window.chrome.webview) window.chrome.webview.addEventListener("message", recordMessage("chrome.webview")); } catch (e) {}

function describe(obj, depth = 0) {
  const out = {};
  if (obj === null || obj === undefined) return String(obj);
  let keys = [];
  try { for (const k in obj) keys.push(k); } catch (e) { return "(not enumerable: " + e.message + ")"; }
  try { keys = keys.concat(Object.getOwnPropertyNames(obj)); } catch (e) {}
  for (const k of [...new Set(keys)].slice(0, 80)) {
    let v; try { v = obj[k]; } catch (e) { out[k] = "(error reading)"; continue; }
    const t = typeof v;
    out[k] = t === "function" ? "function(" + (v.length ?? "") + ")" : t === "object" && v && depth < 1 ? describe(v, depth + 1) : t;
  }
  return out;
}

export function diagnostics(error) {
  const r = {
    error: error || null,
    recentFailures: errorLog.slice(),
    bridge: bridgeMode, navigatorAnswered: navigatorAnswered(),
    navigatorC4: (() => { try { return typeof C4 === "undefined" ? false : describe(C4); } catch (e) { return "error: " + e.message; } })(),
    href: location.href, protocol: location.protocol, referrer: document.referrer, userAgent: navigator.userAgent,
    inFrame: (() => { try { return window.parent !== window; } catch (e) { return "cross-origin parent"; } })(),
    hasOpener: !!window.opener,
    chromeWebview: !!(window.chrome && window.chrome.webview),
    chromeWebviewHostObjects: (() => { try { return !!(window.chrome && window.chrome.webview && window.chrome.webview.hostObjects); } catch (e) { return "error"; } })(),
    external: (() => { try { return describe(window.external); } catch (e) { return "error: " + e.message; } })(),
    messages,
  };
  // globals that a blank page doesn't have = what the host (or our own bundle) added
  try {
    const f = document.createElement("iframe"); f.style.display = "none"; document.body.appendChild(f);
    const base = new Set(Object.getOwnPropertyNames(f.contentWindow)); f.remove();
    const extra = Object.getOwnPropertyNames(window).filter(k => !base.has(k) && !/^(webpack|__|React|_reactListening|on)/.test(k));
    r.extraGlobals = {};
    for (const k of extra.slice(0, 60)) { let v; try { v = window[k]; } catch (e) { r.extraGlobals[k] = "(error)"; continue; } r.extraGlobals[k] = typeof v === "object" && v ? describe(v) : typeof v; }
  } catch (e) { r.extraGlobals = "error: " + e.message; }
  return r;
}
