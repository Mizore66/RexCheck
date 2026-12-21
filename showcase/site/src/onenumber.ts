import { $, $$, BAND_VAR, advice, band, clamp, easeInOut, flagsFor, reducedMotion, whenNear, type Band } from "./lib";

/** Beat 3: drag the score from 0 to 100; the band, the word, the instruction and the flags follow. */
const RANGE: Record<Band, string> = { SAFE: "80 to 100", WARNING: "50 to 79", DANGER: "0 to 49" };

export function initOneNumber() {
  const rail = $("#on-rail"), tks = $("#on-tks"), thumbRun = $("#on-thumbrun"), thumbV = $("#on-thumbv");
  const panel = $("#on-panel"), big = $("#on-big"), word = $("#on-word"), say = $("#on-say"), range = $("#on-range");
  const hint = $("#on-hint");
  const flagEls = Object.fromEntries($$(".on-flag").map((li) => [li.dataset.f!, li]));

  const frag = document.createDocumentFragment();
  for (let i = 0; i <= 100; i++) {
    const t = document.createElement("span");
    t.className = "on-tk " + (i < 50 ? "d" : i < 80 ? "w" : "s") + (i % 10 === 0 ? " ten" : "");
    frag.appendChild(t);
  }
  tks.appendChild(frag);
  const tickEls = [...tks.children] as HTMLElement[];

  let v = -1, curBand: Band | "" = "", sweeping = 0;
  function setV(nv: number, fromUser = false) {
    nv = clamp(Math.round(nv), 0, 100);
    if (fromUser && sweeping) { cancelAnimationFrame(sweeping); sweeping = 0; }
    if (nv === v) return;
    v = nv;
    const b = band(v);
    big.textContent = String(v); thumbV.textContent = String(v);
    // The hint sits on the far side of the thumb, so the value tag never covers it.
    const side = v < 50 ? "r" : "l";
    if (hint.dataset.side !== side) {
      hint.dataset.side = side;
      hint.classList.remove("flip"); void hint.offsetWidth; hint.classList.add("flip");
    }
    thumbRun.style.setProperty("--v", String(v));
    if (b !== curBand) {
      const first = curBand === "";
      curBand = b; panel.dataset.band = b;
      const sp = word.querySelector("span")!;
      sp.textContent = b;
      if (!first) { sp.classList.remove("swap"); void sp.offsetWidth; sp.classList.add("swap"); }
      say.textContent = advice(b);
      range.textContent = RANGE[b];
    }
    const f = flagsFor(v), col = BAND_VAR[b];
    for (const k of Object.keys(f) as (keyof typeof f)[]) {
      const li = flagEls[k], [on, val] = f[k];
      li.dataset.on = on ? "1" : "0";
      li.style.setProperty("--flagc", col);
      li.style.setProperty("--wash", b === "DANGER" ? "rgba(255,75,43,.12)" : "rgba(244,180,0,.16)");
      li.querySelector(".on-v")!.textContent = val;
      const s = li.querySelector<HTMLElement>(".on-s")!;
      s.textContent = on ? s.dataset.raised! : s.dataset.clear!;
    }
    rail.setAttribute("aria-valuenow", String(v));
    rail.setAttribute("aria-valuetext", `${v}, ${b}, ${advice(b).toLowerCase()}`);
  }
  setV(88);

  const valAt = (x: number) => { const r = rail.getBoundingClientRect(); return ((x - r.left) / r.width) * 100; };
  function lens(at: number | null) {
    for (let i = 0; i <= 100; i++) {
      const d = at == null ? 9 : (i - at) / 5;
      tickEls[i].style.setProperty("--s", at == null ? "1" : (1 + 1.5 * Math.exp(-d * d)).toFixed(3));
    }
  }
  let dragging = false;
  const hideHint = () => (hint.style.opacity = "0");
  rail.addEventListener("pointerdown", (e) => { dragging = true; rail.setPointerCapture(e.pointerId); const a = valAt(e.clientX); setV(a, true); lens(clamp(a, 0, 100)); hideHint(); });
  rail.addEventListener("pointermove", (e) => {
    if (e.pointerType === "mouse" || dragging) { const a = valAt(e.clientX); setV(a, true); lens(clamp(a, 0, 100)); hideHint(); }
  });
  const end = () => { dragging = false; lens(null); };
  rail.addEventListener("pointerup", end);
  rail.addEventListener("pointercancel", end);
  rail.addEventListener("pointerleave", () => { if (!dragging) lens(null); });
  rail.addEventListener("keydown", (e) => {
    const step = e.shiftKey ? 10 : 1;
    const map: Record<string, number> = { ArrowRight: v + step, ArrowUp: v + step, ArrowLeft: v - step, ArrowDown: v - step, Home: 0, End: 100, PageUp: v + 10, PageDown: v - 10 };
    if (e.key in map) { e.preventDefault(); setV(map[e.key], true); hideHint(); }
  });

  // First time the beat is in view, the scale sweeps once by itself, then hands over.
  if (!reducedMotion()) {
    whenNear($(".on-stage"), () => {
      const keys: [number, number][] = [[0, 88], [900, 100], [2100, 8], [3300, 72]];
      const t0 = performance.now();
      const step = (now: number) => {
        const t = now - t0; let i = 0;
        while (i < keys.length - 2 && t > keys[i + 1][0]) i++;
        const [ta, va] = keys[i], [tb, vb] = keys[i + 1];
        const k = Math.min(1, (t - ta) / (tb - ta));
        const val = va + (vb - va) * easeInOut(k);
        setV(val); lens(val);
        if (t < keys[keys.length - 1][0]) sweeping = requestAnimationFrame(step); else { sweeping = 0; lens(null); }
      };
      sweeping = requestAnimationFrame(step);
    }, "0px", 0.6);
  }
}
