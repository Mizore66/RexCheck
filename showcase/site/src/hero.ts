import { $, $$, BAND_VAR, advice, band, easeInOut, easeOut, fmt, lex, reducedMotion } from "./lib";

/** Beat 1: one reading, perishing. The loader's hairline fills, then reverses into the shelf-life bar. */
type Reading = { pair: string; net: string; score: number; reasons: [string, string][] };

const SHELF_MS = 15000;   // sped up 12× for the page; 180 s in the product
const PRODUCT_S = 180;

export function initHero(onLoaded: () => void) {
  const doc = document.documentElement;
  const RM = reducedMotion();
  const NOLOADER = RM || new URLSearchParams(location.search).has("noloader");

  const hero = $("#hero"), reading = $("#hr-reading"), track = $("#hr-track");
  const solid = $("#hr-solid"), hatch = $("#hr-hatch");
  const chip = $("#hr-chip"), adv = $("#hr-advice"), reasonsEl = $("#hr-reasons");
  const counts = $$(".js-count"), live = $("#hr-live"), mark = $(".hd-mark i"), menuBar = $(".mn-bar");
  const pairEl = $("#hr-pair"), netEl = $("#hr-net");

  const deck: Reading[] = $$("#hero .hr-deck > li").map((li) => ({
    pair: li.dataset.pair!, net: li.dataset.net!, score: Number(li.dataset.score),
    reasons: $$("span", li).map((s) => [s.dataset.k!, s.textContent!] as [string, string]),
  }));

  let idx = 0, pool = deck[0];
  let phase: "loading" | "fresh" | "stale" | "arriving" | "still" = "loading";
  let elapsed = 0, rate = 1, last = 0, lastShown = -1, p = 0, loadStart = 0, fontsOK = false, arriveStart = 0;
  let finishing: { t: number; from: number } | null = null;

  const dotClip = $("#hr-dotclip");
  const setP = (v: number) => { p = v; track.style.setProperty("--p", v.toFixed(4)); dotClip.style.setProperty("--p", v.toFixed(4)); mark.style.setProperty("--p", v.toFixed(3)); menuBar.style.setProperty("--p", v.toFixed(3)); };
  const mnNum = $(".js-mn-num"), mnChip = $(".js-mn-chip"), mnPair = $(".js-mn-pair"), mnNet = $(".js-mn-net");
  const setNum = (t: string) => { solid.textContent = t; hatch.textContent = t; mnNum.textContent = t; };
  const gloss = chip.title;
  const setChip = (b: string) => {
    chip.dataset.band = b; chip.textContent = b; mnChip.dataset.band = b; mnChip.textContent = b;
    hero.dataset.band = b;
    if (b === "SAFE") chip.title = gloss; else chip.removeAttribute("title");
  };

  function renderPool(r: Reading, announce = true) {
    const b = band(r.score);
    pairEl.textContent = r.pair; netEl.textContent = r.net; mnPair.textContent = r.pair; mnNet.textContent = r.net;
    setChip(b); adv.textContent = advice(b);
    reasonsEl.style.setProperty("--flag", BAND_VAR[b]);
    const lis = $$("li", reasonsEl);
    r.reasons.forEach(([k, t], i) => { const li = lis[i]; if (!li) return; li.dataset.k = k; li.querySelector("span")!.textContent = t; });
    if (announce) live.textContent = `${r.pair}, ${r.net}: ${r.score}, ${b}, ${advice(b).toLowerCase()}. ${lex("good-for")}`;
  }
  function showCount(remainFrac: number) {
    const s = Math.max(0, Math.ceil(remainFrac * PRODUCT_S));
    if (s === lastShown) return;
    lastShown = s;
    const t = phase === "stale" ? lex("expired") : phase === "loading" ? lex("taking") : `${lex("expires")} ${fmt(s)}`;
    counts.forEach((c) => (c.textContent = t));
    track.setAttribute("aria-valuenow", String(s));
  }
  function goStale() {
    phase = "stale"; setP(0);
    hero.dataset.state = "stale";
    lastShown = -1; showCount(0);
    setChip("STALE");
    adv.textContent = advice("STALE");
    live.textContent = `${pool.pair} ${lex("stale-hero")}`;
    setTimeout(() => setNum("––"), 520);
    setTimeout(arrive, 2700);
  }
  function arrive() {
    idx = (idx + 1) % deck.length; pool = deck[idx];
    renderPool(pool);
    hero.dataset.state = "fresh";
    phase = "arriving"; arriveStart = performance.now();
    hero.classList.add("arriving", "counting");
    setNum("00");
  }
  function settle() {
    phase = "fresh"; elapsed = 0; rate = 1; lastShown = -1;
    hero.classList.remove("counting");
  }

  function frame(now: number) {
    const dt = Math.min(64, now - (last || now)); last = now;
    if (phase === "loading") {
      const t = now - loadStart;
      if (!finishing && ((fontsOK && t > 1450) || t > 2400)) finishing = { t: now, from: p };
      if (finishing) {
        const k = Math.min(1, (now - finishing.t) / 380);
        setP(finishing.from + (1 - finishing.from) * easeOut(k));
        if (k >= 1) { settle(); doc.classList.add("loaded"); onLoaded(); }
      } else {
        setP(0.86 * easeOut(Math.min(1, t / 1500)));
      }
      setNum(String(Math.round(pool.score * p)).padStart(2, "0"));
      showCount(p);
    } else if (phase === "fresh") {
      elapsed += dt * rate;
      const rem = 1 - elapsed / SHELF_MS;
      if (rem <= 0) goStale(); else { setP(rem); showCount(rem); }
    } else if (phase === "arriving") {
      const k = Math.min(1, (now - arriveStart) / 900);
      const e = easeInOut(k);
      setP(e); setNum(String(Math.round(pool.score * e)).padStart(2, "0"));
      if (lastShown !== -2) { counts.forEach((c) => (c.textContent = lex("fresh"))); lastShown = -2; }
      if (k >= 1) { settle(); setNum(String(pool.score)); setTimeout(() => hero.classList.remove("arriving"), 1200); }
    }
    if (phase !== "still") requestAnimationFrame(frame);
  }

  // Skip ahead: fast-forward this reading to its expiry.
  $$(".js-skip").forEach((b) => b.addEventListener("click", () => {
    if (phase === "fresh") rate = Math.max(1, (SHELF_MS - elapsed) / 650);
  }));

  // Hover the score: its reasons unfold; leave: they fold. Tap on touch.
  const numBtn = $("#hr-numbtn");
  let lastPointer = "mouse";
  const setOpen = (on: boolean) => { reading.classList.toggle("open", on); numBtn.setAttribute("aria-expanded", String(on)); };
  reading.addEventListener("pointerenter", (e) => { lastPointer = e.pointerType; if (e.pointerType === "mouse") setOpen(true); });
  reading.addEventListener("pointerleave", (e) => { if (e.pointerType === "mouse") setOpen(false); });
  numBtn.addEventListener("pointerdown", (e) => (lastPointer = e.pointerType));
  numBtn.addEventListener("click", () => {
    if (lastPointer !== "mouse" || !reading.classList.contains("open")) setOpen(!reading.classList.contains("open"));
  });
  if (matchMedia("(hover: none)").matches) {
    // Touch: the reasons start open (there is no hover to reveal them); a tap folds them.
    const h = $(".hr-hint-t"); h.textContent = h.dataset.touch ?? h.textContent;
    setOpen(true);
  }

  renderPool(pool, false);
  hero.classList.add("is-in");
  if (RM) {
    // A still, complete page: one current reading, the bar part-drained, nothing moving.
    phase = "still"; setP(0.62); setNum(String(pool.score));
    counts.forEach((c) => (c.textContent = `${lex("expires")} 1:52`));
    track.setAttribute("aria-valuenow", "112");
    setOpen(true);
    doc.classList.add("in", "loaded"); onLoaded();
  } else if (NOLOADER) {
    setP(1); setNum(String(pool.score)); settle();
    doc.classList.add("in", "loaded"); onLoaded();
    requestAnimationFrame(frame);
  } else {
    setP(0); setNum("00"); hero.classList.add("counting");
    const fontsReady = (document as Document & { fonts?: FontFaceSet }).fonts?.ready;
    if (fontsReady) fontsReady.then(() => (fontsOK = true)); else fontsOK = true;
    requestAnimationFrame((now) => { loadStart = now; doc.classList.add("in"); requestAnimationFrame(frame); });
  }
  // A hidden tab doesn't let a reading expire unseen.
  document.addEventListener("visibilitychange", () => { last = 0; });
}
