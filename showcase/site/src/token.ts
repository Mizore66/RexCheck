import { $, $$, BAND_VAR, advice, band, easeOut, fmt, hash, lex, reducedMotion, whenNear } from "./lib";

/**
 * Beat 5: every pool for a token. Shaped like TokenAssessment.aggregate:
 * pool_count, eligible_count, excluded_count, coverage complete/partial/none,
 * min/avg/max over fresh pools only. Pools, tickers and scores are illustrative.
 */
const NET: Record<string, string> = {
  eth: "Ethereum", solana: "Solana", base: "Base", arbitrum: "Arbitrum",
  polygon_pos: "Polygon", bsc: "BNB Chain", avalanche: "Avalanche", optimism: "Optimism",
};

// [pair, network, score, seconds left (or -1 for stale), refreshes after expiry]
type Seed = [string, string, number, number, boolean?];
const TOKENS: Record<string, Seed[]> = {
  PEPE: [
    ["PEPE / WETH", "eth", 82, 142], ["PEPE / USDC", "eth", 74, 19], ["PEPE / WETH", "base", 68, 96],
    ["PEPE / WETH", "arbitrum", 61, 163], ["PEPE / USDT", "bsc", 48, 58],
    ["PEPE / SOL", "solana", 77, -1], ["PEPE / WETH", "optimism", 55, -1],
  ],
  WETH: [
    ["WETH / USDT", "arbitrum", 91, 131], ["WETH / USDC", "eth", 88, 27], ["WETH / USDC", "base", 86, 164],
    ["WETH / USDC", "optimism", 84, 77], ["WETH / SOL", "solana", 80, 112], ["WETH / USDC", "polygon_pos", 79, 49],
    ["WETH / USDC", "avalanche", 77, 151], ["WETH / USDT", "bsc", 72, 88],
  ],
  JUP: [
    ["JUP / SOL", "solana", 71, -1, false], ["JUP / USDC", "solana", 66, -1, false], ["JUP / USDT", "solana", 58, -1, false],
  ],
  BONK: [
    ["BONK / SOL", "solana", 57, 120], ["BONK / USDC", "solana", 44, 35], ["BONK / USDC", "solana", 22, 150],
    ["BONK / WETH", "eth", 41, -1],
  ],
  ARB: [
    ["ARB / USDC", "arbitrum", 91, 101], ["ARB / WETH", "arbitrum", 87, 160], ["ARB / USDT", "arbitrum", 83, 23],
    ["ARB / WETH", "eth", 76, 70], ["ARB / USDC", "base", 70, -1],
  ],
  USDC: [
    ["USDC / USDT", "eth", 95, 140], ["USDC / USDT", "arbitrum", 93, 66], ["USDC / DAI", "base", 92, 171],
    ["USDC / USDT", "optimism", 90, 31], ["USDC / SOL", "solana", 89, 118], ["USDC / USDT", "polygon_pos", 88, 92],
    ["USDC / USDT", "bsc", 86, 155], ["USDC / USDT", "avalanche", 85, 44],
  ],
};

/** The page runs RexCheck's 180-second shelf life 4× faster, so a reading expires in front of the visitor. */
const SPEED = 4, TTL = 180;
const vnow = () => (Date.now() / 1000) * SPEED;

type Pool = { pair: string; net: string; addr: string; score: number; last: number | null; fresh: boolean; expiresAt: number; refreshes: boolean; row?: HTMLElement; timer?: number };

const B58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
function shortAddr(seed: string, net: string) {
  let h = hash(seed);
  const pick = (alpha: string, n: number) => { let s = ""; for (let i = 0; i < n; i++) { h = Math.imul(h ^ (h >>> 13), 2654435761) >>> 0; s += alpha[h % alpha.length]; } return s; };
  return net === "solana" ? `${pick(B58, 4)}…${pick(B58, 4)}` : `0x${pick("0123456789abcdef", 4)}…${pick("0123456789abcdef", 4)}`;
}

export function initToken() {
  const form = $<HTMLFormElement>("#tk-form"), input = $<HTMLInputElement>("#tk-q"), list = $("#tk-list");
  const options = $$("#tk-list [role=option]");
  const tries = $$<HTMLButtonElement>(".tk-try button");
  const msgOk = $(".tk-msg-ok"), msgNone = $(".tk-msg-none");
  const rows = $("#tk-rows"), tpl = $<HTMLTemplateElement>("#tk-row-t");
  const sum = $("#tk-sum"), cov = $("#tk-cov");
  const el = {
    sym: $("#tk-sym-t"), pools: $("#tk-pools"), elig: $("#tk-elig"), excl: $("#tk-excl"), nets: $("#tk-nets"), covV: $("#tk-cov-v"),
    avg: $("#tk-avg"), chip: $("#tk-chip"), adv: $("#tk-adv"), min: $("#tk-min"), avgv: $("#tk-avgv"), max: $("#tk-max"),
    span: $("#tk-span"), tick: $("#tk-avgtick"), seg: $("#tk-seg"),
  };
  const section = $("#token"), more = $<HTMLButtonElement>("#tk-more");
  let pools: Pool[] = [];
  /** Phone: five rows, then a toggle for the rest (the stale pools sort last). */
  const SHOWN = 5;
  function paintMore() {
    const extra = pools.slice(SHOWN);
    more.hidden = extra.length === 0;
    const open = rows.classList.contains("all");
    const allStale = extra.every((p) => !p.fresh);
    more.setAttribute("aria-expanded", String(open));
    more.textContent = open ? more.dataset[allStale ? "hide" : "fewer"]! : allStale ? more.dataset.show! : more.dataset.all!.replace("{n}", String(pools.length));
  }
  more.addEventListener("click", () => { rows.classList.toggle("all"); paintMore(); });
  let current = "";
  const RM = reducedMotion();
  const led = $("#tk-led"), ledT = $(".tk-led-t", led);
  let prev: { avg: number | null; min: number; max: number } | null = null;
  let ledHold = 0, tween = 0;

  function flashCell(c: HTMLElement) { c.classList.remove("chg"); void c.offsetWidth; c.classList.add("chg"); }
  function tweenAvg(from: number, to: number) {
    cancelAnimationFrame(tween);
    const t0 = performance.now();
    const step = (now: number) => {
      const k = Math.min(1, (now - t0) / 700);
      el.avg.textContent = String(Math.round(from + (to - from) * easeOut(k)));
      if (k < 1) tween = requestAnimationFrame(step);
    };
    tween = requestAnimationFrame(step);
  }
  function ledSay(kind: string, parts: (string | [string])[]) {
    led.dataset.kind = kind;
    ledT.replaceChildren(...parts.map((x) => {
      if (typeof x === "string") return document.createTextNode(x);
      const b = document.createElement("b"); b.textContent = x[0]; return b;
    }));
  }
  /** Between events the ledger counts down to the next expiry. */
  function ledNext() {
    if (RM || Date.now() < ledHold) return;
    const next = pools.filter((p) => p.fresh).sort((a, b) => a.expiresAt - b.expiresAt)[0];
    if (!next) { if (led.dataset.kind !== "none") ledSay("none", [lex("tk-none")]); return; }
    const s = Math.max(0, Math.ceil(next.expiresAt - vnow()));
    ledSay("next", [`${lex("tk-next")} `, [next.pair], ` · ${NET[next.net]}\u00a0${lex("tk-in")}\u00a0`, [fmt(s)]]);
    led.style.setProperty("--p", Math.max(0, (next.expiresAt - vnow()) / TTL).toFixed(4));
  }
  function ledEvent(kind: "gone" | "back", p: Pool, from: number | null, to: number | null) {
    const change = from != null && to != null && from !== to ? ` ${from} → ${to}` : "";
    ledSay(kind, [[p.pair], ` · ${NET[p.net]} ${lex(kind === "gone" ? "tk-gone" : "tk-back")}`, ...(change ? [[change.trim()] as [string]] : [])]);
    if (change) ledT.insertBefore(document.createTextNode(" "), ledT.lastChild);
    led.classList.remove("pulse"); void led.offsetWidth; led.classList.add("pulse");
    ledHold = Date.now() + 4200;
  }

  function summarise(animate = false) {
    const fresh = pools.filter((p) => p.fresh);
    const scores = fresh.map((p) => p.score);
    const avg = scores.length ? Math.round(scores.reduce((a, b) => a + b, 0) / scores.length) : null;
    const coverage = !pools.length || !fresh.length ? "none" : fresh.length === pools.length ? "complete" : "partial";
    el.pools.textContent = String(pools.length);
    el.elig.textContent = String(fresh.length);
    el.excl.textContent = String(pools.length - fresh.length);
    el.nets.textContent = String(new Set(fresh.map((p) => p.net)).size);
    el.covV.textContent = coverage;
    cov.dataset.coverage = coverage; sum.dataset.coverage = coverage;
    if (avg == null) {
      prev = { avg: null, min: -1, max: -1 };
      cancelAnimationFrame(tween);
      el.avg.textContent = "––";
      el.chip.dataset.band = "UNKNOWN"; el.chip.textContent = "UNKNOWN";
      el.min.textContent = el.avgv.textContent = el.max.textContent = "–";
    } else {
      const b = band(avg), mn = Math.min(...scores), mx = Math.max(...scores);
      if (animate && prev && prev.avg != null && prev.avg !== avg) tweenAvg(prev.avg, avg); else { cancelAnimationFrame(tween); el.avg.textContent = String(avg); }
      if (animate && prev) {
        if (prev.min !== mn) flashCell(el.min);
        if (prev.avg !== avg) { flashCell(el.avgv); flashCell(el.avg); }
        if (prev.max !== mx) flashCell(el.max);
      }
      prev = { avg, min: mn, max: mx };
      el.chip.dataset.band = b; el.chip.textContent = b; el.adv.textContent = advice(b);
      el.min.textContent = String(mn); el.avgv.textContent = String(avg); el.max.textContent = String(mx);
      el.span.style.setProperty("--min", String(mn)); el.span.style.setProperty("--max", String(Math.max(mx, mn + 1)));
      el.tick.style.setProperty("--avg", String(avg));
    }
    // one segment per pool, in table order: verdict colour if current, hatch if excluded
    el.seg.replaceChildren(...pools.map((p) => {
      const i = document.createElement("i");
      i.dataset.fresh = p.fresh ? "1" : "0";
      i.style.setProperty("--c", BAND_VAR[band(p.score)]);
      return i;
    }));
  }

  function paintRow(p: Pool, flash = false) {
    const r = p.row!;
    r.dataset.fresh = p.fresh ? "1" : "0";
    r.querySelector<HTMLElement>(".tk-sq")!.style.setProperty("--c", BAND_VAR[band(p.score)]);
    r.querySelector(".tk-score b")!.textContent = p.fresh ? String(p.score) : "––";
    r.querySelector(".tk-last span")!.textContent = p.last != null ? String(p.last) : "–";
    const fill = r.querySelector<HTMLElement>(".tk-barfill")!;
    if (p.fresh) {
      const left = Math.max(0, p.expiresAt - vnow());
      fill.style.animation = "none"; void fill.offsetWidth; fill.style.animation = "";
      fill.style.setProperty("--dur", `${TTL / SPEED}s`);
      fill.style.setProperty("--del", `${(-(TTL - left) / SPEED).toFixed(2)}s`);
      tickRow(p);
    }
    if (flash) { r.classList.remove("flash", "dropping"); void r.offsetWidth; r.classList.add("flash"); }
  }
  function tickRow(p: Pool) {
    const s = Math.max(0, Math.ceil(p.expiresAt - vnow()));
    p.row!.querySelector(".tk-rem")!.textContent = fmt(s);
  }

  function render(sym: string) {
    pools.forEach((p) => clearTimeout(p.timer));
    const now = vnow();
    pools = TOKENS[sym].map(([pair, net, score, left, refreshes = true], i) => ({
      pair, net, score, refreshes, addr: shortAddr(sym + i + pair + net, net),
      fresh: left > 0, last: left > 0 ? null : score, expiresAt: now + Math.max(0, left),
    }));
    // TokenAssessment order: fresh pools by score, high first; stale pools after.
    pools.sort((a, b) => (a.fresh === b.fresh ? b.score - a.score : a.fresh ? -1 : 1));
    rows.classList.remove("swap");
    rows.replaceChildren(...pools.map((p) => {
      const frag = tpl.content.cloneNode(true) as DocumentFragment;
      const r = frag.firstElementChild as HTMLElement;
      r.querySelector(".tk-pair")!.textContent = p.pair;
      r.querySelector(".tk-net")!.textContent = NET[p.net];
      r.querySelector(".tk-addr")!.textContent = p.addr;
      p.row = r; paintRow(p);
      return r;
    }));
    void rows.offsetWidth; rows.classList.add("swap");
    rows.classList.remove("all"); paintMore();
    el.sym.textContent = sym;
    prev = null; ledHold = 0;
    summarise();
    ledNext();
    msgOk.querySelector(".tk-msg-sym")!.textContent = sym;
    msgOk.querySelector(".tk-msg-n")!.textContent = String(pools.length);
    msgOk.querySelector(".tk-msg-e")!.textContent = String(pools.filter((p) => p.fresh).length);
  }

  // The clock: a reading past its shelf life hatches to stale in place and leaves the average;
  // a fresh one rejoins it. Each change is said once in the ledger, and the cells it moved light up.
  if (!RM) setInterval(() => {
    const now = vnow();
    for (const p of pools) {
      if (!p.fresh) continue;
      if (now >= p.expiresAt) {
        const before = prev?.avg ?? null;
        p.fresh = false; p.last = p.score; paintRow(p);
        p.row!.classList.remove("flash", "dropping"); void p.row!.offsetWidth; p.row!.classList.add("dropping");
        summarise(true); paintMore();
        ledEvent("gone", p, before, prev?.avg ?? null);
        if (p.refreshes) {
          p.timer = window.setTimeout(() => {
            const was = prev?.avg ?? null;
            p.score = Math.max(5, Math.min(98, p.score + Math.round((Math.random() - 0.5) * 8)));
            p.fresh = true; p.expiresAt = vnow() + TTL; p.last = null;
            paintRow(p, true); summarise(true); paintMore();
            ledEvent("back", p, was, prev?.avg ?? null);
          }, 5200 + Math.random() * 2600);
        }
      } else tickRow(p);
    }
    ledNext();
  }, 250);

  // ── search with suggestions (combobox) ──
  let active = -1;
  const visibleOpts = () => options.filter((o) => !o.hidden);
  function openList(show: boolean) {
    list.hidden = !show;
    input.setAttribute("aria-expanded", String(show));
    if (!show) { active = -1; input.removeAttribute("aria-activedescendant"); options.forEach((o) => o.setAttribute("aria-selected", "false")); }
  }
  function filter() {
    const q = input.value.trim().toUpperCase();
    options.forEach((o) => (o.hidden = q !== "" && q !== current && !o.dataset.sym!.includes(q)));
    active = -1; options.forEach((o) => o.setAttribute("aria-selected", "false"));
    openList(visibleOpts().length > 0 && document.activeElement === input);
  }
  function setActive(i: number) {
    const vis = visibleOpts();
    if (!vis.length) return;
    active = (i + vis.length) % vis.length;
    options.forEach((o) => o.setAttribute("aria-selected", "false"));
    vis[active].setAttribute("aria-selected", "true");
    input.setAttribute("aria-activedescendant", vis[active].id);
  }
  function choose(raw: string) {
    const sym = raw.trim().toUpperCase();
    openList(false);
    if (!sym) return;
    if (TOKENS[sym]) {
      input.value = sym;
      msgNone.hidden = true; msgOk.hidden = false;
      delete section.dataset.miss;
      tries.forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.sym === sym)));
      if (sym !== current) { current = sym; render(sym); }
    } else {
      msgOk.hidden = true;
      msgNone.querySelector(".tk-msg-q")!.textContent = sym;
      msgNone.hidden = false;
      if (current) section.dataset.miss = "1";
    }
  }
  input.addEventListener("input", filter);
  input.addEventListener("focus", () => { input.select(); filter(); });
  input.addEventListener("blur", () => setTimeout(() => openList(false), 120));
  input.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown") { e.preventDefault(); if (list.hidden) { options.forEach((o) => (o.hidden = false)); openList(true); } setActive(active + 1); }
    else if (e.key === "ArrowUp") { e.preventDefault(); setActive(active - 1); }
    else if (e.key === "Escape") { openList(false); }
    else if (e.key === "Enter") {
      // Enter takes the highlighted suggestion, or the only one left; an exact symbol goes straight through.
      const vis = visibleOpts(), q = input.value.trim().toUpperCase();
      const pick = active >= 0 ? vis[active] : !TOKENS[q] && vis.length === 1 ? vis[0] : null;
      if (pick) { e.preventDefault(); choose(pick.dataset.sym!); }
    }
  });
  options.forEach((o) => {
    o.addEventListener("pointerdown", (e) => e.preventDefault());
    o.addEventListener("click", () => choose(o.dataset.sym!));
  });
  form.addEventListener("submit", (e) => { e.preventDefault(); choose(input.value); });
  tries.forEach((b) => b.addEventListener("click", () => choose(b.dataset.sym!)));

  choose("PEPE");
  // Restart the clocks when the beat is first seen, so the soonest expiry happens in front of the visitor.
  whenNear($("#token"), () => { const s = current; current = ""; choose(s); }, "0px", 0.2);
}
