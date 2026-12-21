import { $, easeInOut, reducedMotion, watchVisible } from "./lib";

/** Footer: the giant wordmark's fill drains like a shelf-life bar, goes stale, and is refilled by a fresh reading. Hover refills it. */
const DRAIN_MS = 20000, HOLD_MS = 1600, FILL_MS = 1100;

export function initFooter() {
  const word = $("#ft-word"), clip = $("#ft-clip"), hatchW = $(".ft-w-hatch", word);
  // Fit the wordmark to the footer's width exactly.
  const fit = () => {
    word.style.fontSize = "";
    const fs = parseFloat(getComputedStyle(word).fontSize);
    const w = hatchW.getBoundingClientRect().width;
    if (w) word.style.fontSize = `${(fs * (word.clientWidth / w) * 0.995).toFixed(2)}px`;
  };
  fit();
  document.fonts?.ready.then(fit);
  addEventListener("resize", fit);
  if (reducedMotion()) { clip.style.setProperty("--p", "0.62"); return; }
  let p = 1, phase: "drain" | "hold" | "fill" = "drain", t0 = 0, from = 1, raf = 0, last = 0, on = false;
  const set = (v: number) => { p = v; clip.style.setProperty("--p", v.toFixed(4)); };
  const refill = () => { if (phase !== "fill") { phase = "fill"; t0 = performance.now(); from = p; } };
  function frame(now: number) {
    const dt = Math.min(64, now - (last || now)); last = now;
    if (phase === "drain") {
      set(Math.max(0, p - dt / DRAIN_MS));
      if (p <= 0) { phase = "hold"; t0 = now; }
    } else if (phase === "hold") {
      if (now - t0 > HOLD_MS) refill();
    } else {
      const k = Math.min(1, (now - t0) / FILL_MS);
      set(from + (1 - from) * easeInOut(k));
      if (k >= 1) phase = "drain";
    }
    raf = on ? requestAnimationFrame(frame) : 0;
  }
  watchVisible(word, (v) => { on = v; last = 0; if (v && !raf) raf = requestAnimationFrame(frame); });
  word.addEventListener("pointerenter", refill);
  word.addEventListener("click", refill);
}
