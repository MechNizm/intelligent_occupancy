import React, { useEffect, useState } from "react";
import { currentTheme, setTheme } from "./api.js";

// Light / dark switch for every page. The choice is remembered in this browser.
export function ThemeToggle() {
  const [theme, set] = useState(currentTheme());
  useEffect(() => {
    const mq = matchMedia("(prefers-color-scheme: dark)");
    const f = () => set(currentTheme());
    mq.addEventListener ? mq.addEventListener("change", f) : mq.addListener(f);
    window.addEventListener("io-theme", f);
    return () => { window.removeEventListener("io-theme", f); mq.removeEventListener ? mq.removeEventListener("change", f) : mq.removeListener(f); };
  }, []);
  const dark = theme === "dark";
  const next = dark ? "light" : "dark";
  const st = { fill: "none", stroke: "currentColor", strokeWidth: 1.8, strokeLinecap: "round", strokeLinejoin: "round" };
  return <button type="button" className="btn small theme-toggle" aria-label={`Switch to ${next} mode`} title={`Switch to ${next} mode`}
    onClick={() => { setTheme(next); set(next); }}>
    <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true">
      {dark ? <path d="M20 14.5A8 8 0 019.5 4a8 8 0 1010.5 10.5z" {...st} />
        : <><circle cx="12" cy="12" r="4" {...st} />{[0, 45, 90, 135, 180, 225, 270, 315].map(a => { const r = a * Math.PI / 180;
          return <line key={a} x1={12 + Math.cos(r) * 7} y1={12 + Math.sin(r) * 7} x2={12 + Math.cos(r) * 9.5} y2={12 + Math.sin(r) * 9.5} {...st} />; })}</>}
    </svg>
    <span>{dark ? "Dark" : "Light"}</span>
  </button>;
}
