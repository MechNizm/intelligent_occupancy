import React, { useEffect, useState } from "react";
import { diagnostics } from "./diag.js";

// Shown when a page can't reach the driver: a report the installer copies and sends back.
export function Diagnostics({ error }) {
  const [text, setText] = useState("Collecting…");
  const [copied, setCopied] = useState(false);
  useEffect(() => { const t = setTimeout(() => setText(JSON.stringify(diagnostics(error ? String(error.message || error) : null), null, 2)), 3000); return () => clearTimeout(t); }, []);
  function copy() {
    const el = document.getElementById("diag-text");
    const done = () => { setCopied(true); setTimeout(() => setCopied(false), 2000); };
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).then(done).catch(() => { el.select(); document.execCommand && document.execCommand("copy"); done(); });
    else { el.select(); try { document.execCommand("copy"); done(); } catch (e) {} }
  }
  return <div className="card" style={{ marginTop: 16, maxWidth: 900 }}>
    <h2>Page diagnostics</h2>
    <p className="muted">Copy this report and send it to the driver developer. It lists what Composer or the touchscreen gives this page, so the connection to the driver can be finished. Nothing is sent automatically.</p>
    <textarea id="diag-text" readOnly value={text} rows={16} style={{ width: "100%", fontFamily: "monospace", fontSize: 12 }} onFocus={e => e.target.select()} />
    <div className="row" style={{ marginTop: 8 }}><button className="btn" type="button" onClick={copy}>{copied ? "Copied" : "Copy report"}</button></div>
  </div>;
}
