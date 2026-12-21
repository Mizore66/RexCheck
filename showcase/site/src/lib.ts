export type Band = "SAFE" | "WARNING" | "DANGER";

export const $ = <T extends Element = HTMLElement>(s: string, root: ParentNode = document) => root.querySelector(s) as T;
export const $$ = <T extends Element = HTMLElement>(s: string, root: ParentNode = document) => [...root.querySelectorAll(s)] as T[];

export const reducedMotion = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
export const canHover = () => matchMedia("(hover: hover) and (pointer: fine)").matches;

/** Words live in the HTML (<dl id="lex">); script only looks them up. */
let lexMap: Record<string, string> | null = null;
export function lex(key: string): string {
  if (!lexMap) {
    lexMap = {};
    const dts = $$("#lex dt");
    for (const dt of dts) lexMap[dt.textContent!.trim()] = (dt.nextElementSibling?.textContent ?? "").trim();
  }
  return lexMap[key] ?? key;
}

export const band = (s: number): Band => (s >= 80 ? "SAFE" : s >= 50 ? "WARNING" : "DANGER");
export const BAND_VAR: Record<Band, string> = { SAFE: "var(--jade)", WARNING: "var(--saffron)", DANGER: "var(--verm)" };
export const advice = (b: Band | "STALE") => lex(b);

export const fmt = (s: number) => `${Math.floor(s / 60)}:${String(Math.max(0, s) % 60).padStart(2, "0")}`;
export const clamp = (v: number, a: number, b: number) => Math.max(a, Math.min(b, v));
export const lerp = (a: number, b: number, t: number) => a + (b - a) * t;
export const easeOut = (t: number) => 1 - Math.pow(1 - t, 3);
export const easeInOut = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);

export const money = (v: number) =>
  v < 1e4 ? "$" + Math.round(v).toLocaleString("en-US") : v < 1e6 ? "$" + Math.round(v / 1e3) + "K" : "$" + (v / 1e6).toFixed(1) + "M";

/** Illustrative flag values for a pool at score s. Thresholds are RexCheck's: $10,000, 10× reserve, 1 hour. */
export function flagsFor(s: number) {
  const thin = s < 50, wash = s < 30 || (s >= 50 && s < 65), young = s < 50 || (s >= 65 && s < 80);
  const liq = thin ? lerp(900, 9400, s / 49) : Math.exp(lerp(Math.log(18e3), Math.log(48e6), (s - 50) / 50));
  const vol = wash ? lerp(22, 10.4, s < 30 ? s / 29 : (s - 50) / 14) : lerp(4.2, 0.3, s / 100);
  let age: string;
  if (young) {
    const m = Math.round(s < 50 ? lerp(6, 52, s / 49) : lerp(14, 55, (s - 65) / 14));
    age = m + " min";
  } else {
    const d = Math.round(s < 80 ? lerp(2, 30, (s - 50) / 14) : lerp(45, 1100, (s - 80) / 20));
    age = d < 60 ? d + (d === 1 ? " day" : " days") : d < 365 ? Math.round(d / 30) + " months" : (d / 365).toFixed(1).replace(".0", "") + " years";
  }
  return {
    thin: [thin, money(liq)] as const,
    wash: [wash, vol.toFixed(1) + "× reserve"] as const,
    young: [young, age] as const,
  };
}

/** Small deterministic hash for demo values. */
export function hash(str: string): number {
  let h = 2166136261;
  for (let i = 0; i < str.length; i++) { h ^= str.charCodeAt(i); h = Math.imul(h, 16777619); }
  return h >>> 0;
}

/** Run once when an element nears the viewport. */
export function whenNear(el: Element, fn: () => void, rootMargin = "0px", threshold = 0) {
  if (!("IntersectionObserver" in window)) { fn(); return; }
  const io = new IntersectionObserver((es) => {
    if (es.some((e) => e.isIntersecting)) { io.disconnect(); fn(); }
  }, { rootMargin, threshold });
  io.observe(el);
}

/** Track whether an element is on screen. */
export function watchVisible(el: Element, fn: (on: boolean) => void, threshold = 0) {
  if (!("IntersectionObserver" in window)) { fn(true); return; }
  new IntersectionObserver((es) => es.forEach((e) => fn(e.isIntersecting)), { threshold }).observe(el);
}
