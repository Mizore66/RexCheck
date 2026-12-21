// The board beat: every pool across eight networks as a mark on a hairline half-dial.
// A reading flares in its verdict colour, drains over its shelf life, then goes stale (outline + slash).
// Contract: mountBoard receives the empty .bd-stage element inside <section data-beat="board">.

type Band = "SAFE" | "WARNING" | "DANGER";

interface Net { name: string; n: number; base: string[]; quote: string[]; sol?: boolean }

// Inner ring first. Pool counts are illustrative; bigger networks sit on the longer outer rings.
const NETS: Net[] = [
  { name: "Optimism", n: 104, base: ["OP", "VELO", "WLD", "SNX"], quote: ["USDC", "WETH"] },
  { name: "Avalanche", n: 132, base: ["WAVAX", "JOE", "sAVAX", "COQ"], quote: ["USDC", "WAVAX"] },
  { name: "Polygon", n: 176, base: ["POL", "QUICK", "AAVE", "GHST"], quote: ["USDC", "WETH"] },
  { name: "Arbitrum", n: 228, base: ["ARB", "GMX", "MAGIC", "PENDLE"], quote: ["WETH", "USDC"] },
  { name: "BNB Chain", n: 304, base: ["WBNB", "CAKE", "XVS", "TWT"], quote: ["USDT", "WBNB"] },
  { name: "Base", n: 352, base: ["AERO", "BRETT", "DEGEN", "TOSHI"], quote: ["WETH", "USDC"] },
  { name: "Solana", n: 402, base: ["SOL", "JUP", "BONK", "WIF", "RAY"], quote: ["USDC", "SOL"], sol: true },
  { name: "Ethereum", n: 450, base: ["WETH", "PEPE", "LINK", "UNI", "LDO", "ENA"], quote: ["USDC", "WETH", "USDT"] },
];
const RISKY = ["MOTH", "ZEPH", "KIRA", "LUMEN", "PIP", "VANTA", "ORBO", "DUSK", "FERN", "QUILL", "NIMB", "TOAD"];

const LIFE = 20;                 // demo shelf life, seconds
const SPEED = 180 / LIFE;        // the product's 180 s, compressed
const HOLD = 1.6;                // a new reading holds its verdict colour this long…
const FADE = 0.7;                // …then settles to white
const PULSE = 0.65;              // ring pulse on arrival
const TARGET = 0.7;              // share of pools with a current reading
const LENS = 56;                 // lens radius, css px
const PI = Math.PI;

const BAND_OF = (s: number): Band => (s >= 80 ? "SAFE" : s >= 50 ? "WARNING" : "DANGER");
const ADVICE: Record<Band, string> = { SAFE: "Trade with caution", WARNING: "Monitor closely", DANGER: "Do not trade" };
const BAND_IX: Record<Band, number> = { SAFE: 0, WARNING: 1, DANGER: 2 };

function rng(seed: number) {
  return () => {
    seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const rand = rng(0x5ea1);
const pick = <T,>(a: T[]): T => a[Math.floor(rand() * a.length)];
const gauss = () => (rand() + rand() + rand() - 1.5) * 1.15;

function tok(el: Element, name: string, fallback: string): string {
  const v = getComputedStyle(el).getPropertyValue(name).trim();
  return v || fallback;
}

function money(v: number): string {
  if (v >= 1e9) return `$${(v / 1e9).toFixed(1)}B`;
  if (v >= 1e6) return `$${(v / 1e6).toFixed(1)}M`;
  if (v >= 1e4) return `$${Math.round(v / 1e3)}K`;
  return `$${Math.round(v).toLocaleString("en-US")}`;
}
function ageWords(h: number): string {
  if (h < 1) return `${Math.max(2, Math.round(h * 60))} minutes old`;
  if (h < 48) return `${Math.round(h)} hours old`;
  if (h < 24 * 60) return `${Math.round(h / 24)} days old`;
  if (h < 24 * 365 * 2) return `${Math.round(h / 24 / 30)} months old`;
  return `${Math.round(h / 24 / 365)} years old`;
}
function clock(s: number): string {
  const v = Math.max(0, Math.ceil(s));
  return `${Math.floor(v / 60)}:${String(v % 60).padStart(2, "0")}`;
}
const fmt = (n: number) => n.toLocaleString("en-US");
const HEX = "0123456789abcdef";
const B58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
const chars = (set: string, n: number) => Array.from({ length: n }, () => set[Math.floor(rand() * set.length)]).join("");

interface Layout {
  phone: boolean; W: number; H: number; cx: number; cy: number; a0: number;
  R: number; rIn: number; band: number; ringR: number[]; mark: number;
}

export function mountBoard(stage: HTMLElement): void {
  if (stage.dataset.mounted === "1") return;
  stage.dataset.mounted = "1";

  const C = {
    jade: tok(stage, "--jade", "#14B886"),
    saffron: tok(stage, "--saffron", "#F4B400"),
    verm: tok(stage, "--verm", "#FF4B2B"),
  };
  const BAND_COL = [C.jade, C.saffron, C.verm];

  // ───────── pools ─────────
  const N = NETS.reduce((a, n) => a + n.n, 0);
  const ring = new Uint8Array(N);
  const born = new Float64Array(N);
  const score = new Uint8Array(N);
  const qual = new Float32Array(N);
  const liq = new Float32Array(N);
  const volR = new Float32Array(N);
  const ageH = new Float32Array(N);
  const pair: string[] = new Array(N);
  const addr: string[] = new Array(N);
  const ringStart: number[] = [];
  {
    let i = 0;
    NETS.forEach((net, k) => {
      ringStart.push(i);
      for (let j = 0; j < net.n; j++, i++) {
        ring[i] = k;
        const r = rand();
        const q = r < 0.6 ? 84 + rand() * 14 : r < 0.86 ? 58 + rand() * 20 : 18 + rand() * 30;
        qual[i] = q;
        const risky = q < 50 || (q < 70 && rand() < 0.4);
        liq[i] = risky && rand() < 0.55 ? 1500 + rand() * 8000 : Math.exp(Math.log(2e4) + rand() * Math.log(4e3));
        volR[i] = risky && rand() < 0.35 ? 11 + rand() * 30 : Math.exp(gauss() * 0.9 - 0.6);
        ageH[i] = risky && rand() < 0.3 ? 0.1 + rand() * 0.8 : Math.exp(Math.log(30) + rand() * Math.log(900));
        const b = risky && rand() < 0.7 ? pick(RISKY) : pick(net.base);
        let qt = pick(net.quote);
        if (qt === b) qt = net.quote.find((x) => x !== b) ?? "USDC";
        pair[i] = `${b} / ${qt}`;
        addr[i] = net.sol ? `${chars(B58, 4)}…${chars(B58, 4)}` : `0x${chars(HEX, 4)}…${chars(HEX, 4)}`;
      }
    });
    ringStart.push(N);
  }
  const flagBits = (i: number) => (liq[i] < 1e4 ? 1 : 0) | (volR[i] > 10 ? 2 : 0) | (ageH[i] < 1 ? 4 : 0);
  function rescore(i: number) {
    const f = flagBits(i);
    let s = qual[i] + gauss() * 4 - (f & 1 ? 24 : 0) - (f & 2 ? 20 : 0) - (f & 4 ? 14 : 0);
    score[i] = Math.max(6, Math.min(99, Math.round(s)));
  }
  let t = 0;
  for (let i = 0; i < N; i++) {
    rescore(i);
    born[i] = rand() < TARGET ? t - rand() * LIFE : t - LIFE - rand() * LIFE * 0.7;
  }
  function refresh(i: number) {
    liq[i] *= Math.exp(gauss() * 0.04);
    volR[i] *= Math.exp(gauss() * 0.12);
    rescore(i);
    born[i] = t;
    pulses.push({ i, t0: t });
  }

  // ───────── DOM ─────────
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const canvas = document.createElement("canvas");
  const ctx = reduce ? null : canvas.getContext("2d");
  const poster = !ctx;
  stage.classList.add("bd-host");
  stage.innerHTML = `
    <div class="bd-legend" aria-hidden="true">
      <span><i class="bd-g bd-g-new"><b></b><b></b><b></b></i>New reading, in its verdict colour</span>
      <span><i class="bd-g bd-g-cur"></i>Current, draining over its shelf life</span>
      <span><i class="bd-g bd-g-stale"></i>Stale: score withheld</span>
    </div>
    <p class="bd-note">Shelf life sped up: 180&nbsp;s in the product. Pools are illustrative.</p>
    <div class="bd-readout" aria-live="off">
      <p class="bd-scope">All eight networks</p>
      <p class="bd-big"><span class="bd-n" data-k="all">${fmt(N)}</span><span class="bd-u">pools</span></p>
      <p class="bd-row">
        <span><i class="bd-g bd-g-cur"></i><b class="bd-n" data-k="cur">0</b> current</span>
        <span><i class="bd-g bd-g-stale"></i><b class="bd-n" data-k="stale">0</b> stale</span>
      </p>
    </div>
    <div class="bd-labels" role="group" aria-label="Isolate a network"></div>
    <button class="bd-next" type="button">Read the next pool<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M2 8h11M9 4l4 4-4 4"/></svg></button>
    <div class="bd-card" aria-hidden="true">
      <button class="bd-close" type="button" aria-label="Close reading">×</button>
      <div class="bd-c-top"><span class="bd-c-pair"></span><span class="bd-c-net"></span></div>
      <p class="bd-c-addr"></p>
      <div class="bd-c-mid">
        <span class="bd-c-score"></span>
        <span class="bd-c-v"><span class="bd-chip"></span><span class="bd-c-adv"></span></span>
      </div>
      <ul class="bd-c-flags"></ul>
      <p class="bd-c-held">Reading expired. RexCheck withholds the score and advice until a fresh one arrives.</p>
      <div class="bd-c-life"><span class="bd-c-exp"></span><span class="bd-c-bar"><i></i></span></div>
      <button class="bd-c-next" type="button">Next pool<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M2 8h11M9 4l4 4-4 4"/></svg></button>
    </div>
    <p class="bd-sr" aria-live="polite"></p>`;
  canvas.className = "bd-canvas";
  canvas.setAttribute("role", "img");
  stage.prepend(canvas);
  let svg: SVGSVGElement | null = null;
  if (poster) {
    svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("class", "bd-poster");
    svg.setAttribute("role", "img");
    canvas.replaceWith(svg);
    stage.classList.add("bd-is-poster");
  }
  const q = <T extends Element>(s: string) => stage.querySelector(s) as T;
  const readout = q<HTMLElement>(".bd-readout");
  const scopeEl = q<HTMLElement>(".bd-scope");
  const nAll = q<HTMLElement>('[data-k="all"]');
  const nCur = q<HTMLElement>('[data-k="cur"]');
  const nStale = q<HTMLElement>('[data-k="stale"]');
  const labelsEl = q<HTMLElement>(".bd-labels");
  const nextBtn = q<HTMLButtonElement>(".bd-next");
  const card = q<HTMLElement>(".bd-card");
  const cPair = q<HTMLElement>(".bd-c-pair");
  const cNet = q<HTMLElement>(".bd-c-net");
  const cAddr = q<HTMLElement>(".bd-c-addr");
  const cScore = q<HTMLElement>(".bd-c-score");
  const cChip = q<HTMLElement>(".bd-chip");
  const cAdv = q<HTMLElement>(".bd-c-adv");
  const cFlags = q<HTMLElement>(".bd-c-flags");
  const cExp = q<HTMLElement>(".bd-c-exp");
  const cBar = q<HTMLElement>(".bd-c-bar i");
  const sr = q<HTMLElement>(".bd-sr");
  const labels = NETS.map((net, k) => {
    const b = document.createElement("button");
    b.type = "button";
    b.className = "bd-label";
    b.textContent = net.name;
    b.setAttribute("aria-pressed", "false");
    b.dataset.k = String(k);
    labelsEl.append(b);
    return b;
  });

  // ───────── layout ─────────
  let L: Layout;
  let dpr = 1;
  const trackR = new Float32Array(N);
  const slot = new Float32Array(N);
  const guides = document.createElement("canvas");

  function computeLayout(): Layout {
    const W = Math.max(280, stage.clientWidth);
    const H = Math.max(320, stage.clientHeight);
    const phone = W < 640 || W / H < 0.9;
    let cx: number, cy: number, R: number, a0: number;
    if (phone) {
      const top = 92, bottom = 50;
      const avail = H - top - bottom;
      R = Math.min(avail / 2 - 4, W - 84);
      cx = Math.max(76, Math.min(W - R - 12, (W - R) / 2 + 20));
      cy = top + avail / 2;
      a0 = -PI / 2;
    } else {
      cy = H - 34;
      R = Math.min(cy - 16, W / 2 - 150, 620);
      cx = W / 2;
      a0 = PI;
    }
    const rIn = R * (phone ? 0.3 : 0.37);
    const band = (R - rIn) / 8;
    const ringR = NETS.map((_, k) => rIn + band * (k + 0.5));
    const mark = R > 420 ? 5 : R > 300 ? 4.5 : 4;
    return { phone, W, H, cx, cy, a0, R, rIn, band, ringR, mark };
  }

  function assignTracks() {
    const pitch = L.mark * 1.62;
    const minSp = L.mark * 1.9;
    const maxT = Math.max(1, Math.floor((L.band * 0.8) / pitch));
    NETS.forEach((net, k) => {
      const r = L.ringR[k];
      const m = Math.min(maxT, Math.max(1, Math.ceil((net.n * minSp) / (PI * r))));
      const radii = Array.from({ length: m }, (_, tI) => r + (tI - (m - 1) / 2) * pitch);
      const sum = radii.reduce((a, b) => a + b, 0);
      let i = ringStart[k];
      let left = net.n;
      radii.forEach((tr, tI) => {
        const n = tI === m - 1 ? left : Math.round((net.n * tr) / sum);
        left -= n;
        for (let j = 0; j < n; j++, i++) {
          trackR[i] = tr;
          slot[i] = (j + 0.5 + (tI % 2) * 0.5) / n;
        }
      });
    });
  }

  function drawGuides() {
    const g = guides.getContext("2d");
    if (!g) return;
    guides.width = canvas.width; guides.height = canvas.height;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.clearRect(0, 0, L.W, L.H);
    const { cx, cy, a0, R, rIn, band } = L;
    const lw = 1 / dpr * Math.max(1, Math.round(dpr));
    g.lineWidth = lw;
    // ring boundaries: faint engraved hairlines
    g.strokeStyle = "rgba(255,255,255,.11)";
    for (let k = 0; k <= 8; k++) {
      g.beginPath(); g.arc(cx, cy, rIn + band * k, a0, a0 + PI); g.stroke();
    }
    // outer graduated rim
    const rim = R + 10;
    g.strokeStyle = "rgba(255,255,255,.42)";
    g.beginPath(); g.arc(cx, cy, rim, a0, a0 + PI); g.stroke();
    g.beginPath();
    for (let d = 0; d <= 180; d += 3) {
      const th = a0 + (d / 180) * PI;
      const len = d % 30 === 0 ? 8 : d % 15 === 0 ? 5 : 3;
      g.moveTo(cx + Math.cos(th) * rim, cy + Math.sin(th) * rim);
      g.lineTo(cx + Math.cos(th) * (rim + len), cy + Math.sin(th) * (rim + len));
    }
    g.stroke();
    // baseline and feet
    g.strokeStyle = "rgba(255,255,255,.6)";
    g.beginPath();
    const ex = R + 22;
    if (L.phone) { g.moveTo(cx, cy - ex); g.lineTo(cx, cy + ex); } else { g.moveTo(cx - ex, cy); g.lineTo(cx + ex, cy); }
    for (let k = 0; k < 8; k++) {
      for (const s of [-1, 1]) {
        const r = L.ringR[k] * s;
        if (L.phone) { g.moveTo(cx, cy + r); g.lineTo(cx - 5, cy + r); } else { g.moveTo(cx + r, cy); g.lineTo(cx + r, cy + 5); }
      }
    }
    if (L.phone) { g.moveTo(cx - 3, cy); g.lineTo(cx + 3, cy); } else { g.moveTo(cx, cy - 3); g.lineTo(cx, cy + 3); }
    g.stroke();
  }

  function placeDom() {
    const { cx, cy, phone } = L;
    stage.classList.toggle("bd-phone", phone);
    labels.forEach((b, k) => {
      const end = k % 2;
      const r = L.ringR[k];
      if (phone) {
        b.style.left = `${cx - 10}px`;
        b.style.top = `${end ? cy + r : cy - r}px`;
      } else {
        b.style.left = `${end ? cx + r : cx - r}px`;
        b.style.top = `${cy + 7}px`;
      }
    });
    // keyboard order follows reading order: left to right on the dial, top to bottom on the phone gauge
    const pos = (b: HTMLElement) => parseFloat(phone ? b.style.top : b.style.left);
    [...labels].sort((a, b) => pos(a) - pos(b)).forEach((b) => labelsEl.append(b));
    if (phone) {
      readout.style.cssText = "";
    } else {
      const w = L.rIn * 1.7;
      readout.style.cssText = `left:${cx - w / 2}px;width:${w}px;bottom:${L.H - cy + 14}px;--bd-big:${Math.round(Math.min(64, L.rIn * 0.3))}px`;
    }
    card.classList.toggle("bd-sheet", phone);
  }

  function resize() {
    L = computeLayout();
    dpr = Math.min(2, window.devicePixelRatio || 1);
    assignTracks();
    if (!poster) {
      canvas.width = Math.round(L.W * dpr);
      canvas.height = Math.round(L.H * dpr);
      canvas.style.width = `${L.W}px`;
      canvas.style.height = `${L.H}px`;
      drawGuides();
    }
    placeDom();
    compute();
    if (poster) drawPoster(); else draw();
  }

  // ───────── per-frame state ─────────
  const off = new Float64Array(8);
  const dirs = [1, -1, 1, -1, 1, -1, 1, -1];
  const omg = NETS.map((_, k) => (0.016 + 0.006 * ((k * 5) % 3)) * dirs[k]);
  let dragOff = 0, dragVel = 0;
  const px = new Float32Array(N), py = new Float32Array(N), sz = new Float32Array(N);
  const st = new Uint8Array(N);       // 0 stale · 1 current
  const lvl = new Float32Array(N);    // remaining shelf life 0..1
  const ca = new Float32Array(N);     // verdict colour strength 0..1
  const vis = new Uint8Array(N);
  let pulses: { i: number; t0: number }[] = [];
  const pending: { i: number; at: number }[] = [];
  let nextWave = 0.4;
  let singlesAcc = 0;

  let mx = -1e4, my = -1e4, lensA = 0, lensOn = false, finePointer = false;
  let iso = -1, isoPinned = -1, nearRing = -1;
  let open = -1, openMode: "hover" | "pin" = "hover", lastNear = 0;
  let curCount = 0, staleCount = 0;

  function compute() {
    const { cx, cy, a0, mark } = L;
    const ramp = 0.07;
    for (let i = 0; i < N; i++) {
      const k = ring[i];
      let u = slot[i] * PI + off[k] + dragOff;
      u -= PI * Math.floor(u / PI);
      const th = a0 + u;
      const x = cx + trackR[i] * Math.cos(th), y = cy + trackR[i] * Math.sin(th);
      px[i] = x; py[i] = y;
      let s = mark * Math.min(1, u / ramp, (PI - u) / ramp);
      vis[i] = s > mark * 0.5 ? 1 : 0;
      if (lensA > 0.01) {
        const dx = x - mx, dy = y - my, d2 = dx * dx + dy * dy;
        if (d2 < LENS * LENS) { const f = 1 - Math.sqrt(d2) / LENS; s *= 1 + 0.75 * lensA * f * f; }
      }
      sz[i] = s;
      const age = t - born[i];
      if (age >= LIFE) { st[i] = 0; lvl[i] = 0; ca[i] = 0; }
      else {
        st[i] = 1; lvl[i] = 1 - age / LIFE;
        ca[i] = age < HOLD ? 1 : age < HOLD + FADE ? 1 - (age - HOLD) / FADE : 0;
      }
    }
  }

  function step(dt: number) {
    t += dt;
    // rotation; the lens slows the rings beneath it
    const rc = Math.hypot(mx - L.cx, my - L.cy);
    for (let k = 0; k < 8; k++) {
      let f = 1;
      if (lensA > 0.01) { const d = (L.ringR[k] - rc) / (L.band * 1.3); f = 1 - 0.9 * lensA * Math.exp(-d * d); }
      off[k] += omg[k] * dt * f;
    }
    dragOff += dragVel * dt;
    dragVel *= Math.exp(-dt * 2.5);
    if (Math.abs(dragVel) < 1e-3) dragVel = 0;
    lensA += ((lensOn ? 1 : 0) - lensA) * Math.min(1, dt * 10);

    // a network batch: a sweep of readings across one sector of one ring
    if (t >= nextWave) {
      nextWave = t + 0.35 + rand() * 0.6;
      let r = rand() * N, k = 0;
      while (k < 7 && r >= NETS[k].n) { r -= NETS[k].n; k++; }
      const w = 0.5 + rand() * 0.7, u0 = rand() * (PI - w), dir = rand() < 0.5 ? 1 : -1;
      for (let i = ringStart[k]; i < ringStart[k + 1]; i++) {
        if (t - born[i] < LIFE * 0.55) continue;
        let u = slot[i] * PI + off[k] + dragOff; u -= PI * Math.floor(u / PI);
        if (u < u0 || u > u0 + w) continue;
        const p = dir > 0 ? (u - u0) / w : 1 - (u - u0) / w;
        if (rand() < 0.9) pending.push({ i, at: t + p * 0.8 + rand() * 0.05 });
      }
    }
    for (let j = pending.length - 1; j >= 0; j--) {
      if (pending[j].at <= t) { refresh(pending[j].i); pending.splice(j, 1); }
    }
    // single readings top the board up to its usual share of current pools
    let cur = 0;
    for (let i = 0; i < N; i++) if (t - born[i] < LIFE) cur++;
    const deficit = TARGET * N - cur - pending.length;
    if (deficit > 0) {
      singlesAcc += deficit * dt * 0.12;
      while (singlesAcc >= 1) {
        singlesAcc -= 1;
        for (let a = 0; a < 6; a++) {
          const i = Math.floor(rand() * N);
          if (t - born[i] >= LIFE) { refresh(i); break; }
        }
      }
    }
    pulses = pulses.filter((p) => t - p.t0 < PULSE);
  }

  // ───────── drawing ─────────
  const lists = { cur: [[], []] as number[][], stale: [[], []] as number[][], col: [[], []] as number[][] };
  function draw() {
    if (!ctx) return;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(guides, 0, 0);
    const lw = Math.max(1, Math.round(dpr));
    const h = lw / 2;
    for (const g of [0, 1]) { lists.cur[g].length = 0; lists.stale[g].length = 0; lists.col[g].length = 0; }
    for (let i = 0; i < N; i++) {
      if (!vis[i]) continue;
      const g = iso >= 0 && ring[i] !== iso ? 0 : 1;
      if (st[i]) { lists.cur[g].push(i); if (ca[i] > 0) lists.col[g].push(i); }
      else lists.stale[g].push(i);
    }
    const box = (i: number) => {
      const S = Math.max(2, Math.round(sz[i] * dpr));
      return [Math.round(px[i] * dpr - S / 2), Math.round(py[i] * dpr - S / 2), S];
    };
    ctx.lineWidth = lw;
    for (const g of [0, 1]) {
      const A = g ? 1 : 0.16;
      // stale: hollow outline struck through with a hatch slash
      ctx.globalAlpha = A * 0.5;
      ctx.strokeStyle = "#fff";
      ctx.beginPath();
      for (const i of lists.stale[g]) {
        const [x, y, S] = box(i);
        ctx.rect(x + h, y + h, S - lw, S - lw);
        ctx.moveTo(x + h, y + S - h); ctx.lineTo(x + S - h, y + h);
      }
      ctx.stroke();
      // current: outline, filled from the bottom by what is left of its shelf life
      ctx.globalAlpha = A * 0.62;
      ctx.beginPath();
      for (const i of lists.cur[g]) { const [x, y, S] = box(i); ctx.rect(x + h, y + h, S - lw, S - lw); }
      ctx.stroke();
      ctx.globalAlpha = A;
      ctx.fillStyle = "#fff";
      ctx.beginPath();
      for (const i of lists.cur[g]) {
        const [x, y, S] = box(i);
        const fh = Math.round(S * lvl[i]);
        if (fh > 0) ctx.rect(x, y + S - fh, S, fh);
      }
      ctx.fill();
      // new readings: verdict colour, settling to white
      for (let b = 0; b < 3; b++) {
        for (let a = 4; a >= 1; a--) {
          ctx.globalAlpha = A * (a / 4);
          ctx.fillStyle = BAND_COL[b];
          ctx.beginPath();
          let any = false;
          for (const i of lists.col[g]) {
            if (BAND_IX[BAND_OF(score[i])] !== b || Math.ceil(ca[i] * 4) !== a) continue;
            const [x, y, S] = box(i);
            ctx.rect(x, y, S, S); any = true;
          }
          if (any) ctx.fill();
        }
      }
    }
    // arrival pulses: a crisp square ring
    for (const p of pulses) {
      if (!vis[p.i]) continue;
      const k = (t - p.t0) / PULSE, e = 1 - (1 - k) ** 3;
      const [x, y, S] = box(p.i);
      const grow = Math.round(e * 6 * dpr) * 2;
      ctx.globalAlpha = (1 - k) * (iso >= 0 && ring[p.i] !== iso ? 0.12 : 0.75);
      ctx.strokeStyle = BAND_COL[BAND_IX[BAND_OF(score[p.i])]];
      ctx.strokeRect(x - grow / 2 + h, y - grow / 2 + h, S + grow - lw, S + grow - lw);
    }
    ctx.globalAlpha = 1;
    ctx.strokeStyle = "#fff";
    // the open reading: corner brackets and a leader line to its card
    if (open >= 0) {
      const [x, y, S] = box(open);
      const pad = 4 * dpr, arm = 3 * dpr;
      const x0 = x - pad + h, y0 = y - pad + h, x1 = x + S + pad - h, y1 = y + S + pad - h;
      ctx.beginPath();
      ctx.moveTo(x0, y0 + arm); ctx.lineTo(x0, y0); ctx.lineTo(x0 + arm, y0);
      ctx.moveTo(x1 - arm, y0); ctx.lineTo(x1, y0); ctx.lineTo(x1, y0 + arm);
      ctx.moveTo(x1, y1 - arm); ctx.lineTo(x1, y1); ctx.lineTo(x1 - arm, y1);
      ctx.moveTo(x0 + arm, y1); ctx.lineTo(x0, y1); ctx.lineTo(x0, y1 - arm);
      ctx.stroke();
      if (!L.phone && cardBox) {
        const { cx: ex, cy: ey } = cardBox;
        const sx = ex > px[open] ? x1 : x0;
        const yy = Math.round(ey * dpr) + h;
        ctx.globalAlpha = 0.75;
        ctx.beginPath();
        ctx.moveTo(sx, Math.round(py[open] * dpr) + h);
        ctx.lineTo(Math.round(ex * dpr) + h, yy);
        ctx.stroke();
        ctx.globalAlpha = 1;
      }
    }
    // the lens: a hairline crosshair
    if (lensA > 0.02 && finePointer) {
      ctx.globalAlpha = lensA * 0.7;
      const X = Math.round(mx * dpr) + h, Y = Math.round(my * dpr) + h, Rr = LENS * dpr;
      ctx.beginPath();
      ctx.arc(X, Y, Rr, 0, PI * 2);
      for (const [ux, uy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        ctx.moveTo(X + ux * (Rr + 3 * dpr), Y + uy * (Rr + 3 * dpr));
        ctx.lineTo(X + ux * (Rr + 10 * dpr), Y + uy * (Rr + 10 * dpr));
        ctx.moveTo(X + ux * 3 * dpr, Y + uy * 3 * dpr);
        ctx.lineTo(X + ux * 8 * dpr, Y + uy * 8 * dpr);
      }
      ctx.stroke();
      ctx.globalAlpha = 1;
    }
  }

  function drawPoster() {
    if (!svg) return;
    const parts: string[] = [];
    const { cx, cy, a0, R, rIn, band } = L;
    const arc = (r: number) => {
      const x0 = cx + Math.cos(a0) * r, y0 = cy + Math.sin(a0) * r;
      const x1 = cx + Math.cos(a0 + PI) * r, y1 = cy + Math.sin(a0 + PI) * r;
      return `M${x0.toFixed(1)} ${y0.toFixed(1)}A${r} ${r} 0 0 1 ${x1.toFixed(1)} ${y1.toFixed(1)}`;
    };
    let rings = "";
    for (let k = 0; k <= 8; k++) rings += arc(rIn + band * k);
    parts.push(`<path d="${rings}" fill="none" stroke="rgba(255,255,255,.11)"/>`);
    let ticks = arc(R + 10);
    for (let d = 0; d <= 180; d += 3) {
      const th = a0 + (d / 180) * PI, r0 = R + 10, r1 = r0 + (d % 30 === 0 ? 8 : d % 15 === 0 ? 5 : 3);
      ticks += `M${(cx + Math.cos(th) * r0).toFixed(1)} ${(cy + Math.sin(th) * r0).toFixed(1)}L${(cx + Math.cos(th) * r1).toFixed(1)} ${(cy + Math.sin(th) * r1).toFixed(1)}`;
    }
    for (let k = 0; k < 8; k++) for (const sgn of [-1, 1]) {
      const r = L.ringR[k] * sgn;
      ticks += L.phone ? `M${cx} ${cy + r}h-5` : `M${cx + r} ${cy}v5`;
    }
    parts.push(`<path d="${ticks}" fill="none" stroke="rgba(255,255,255,.42)"/>`);
    const ex = R + 22;
    parts.push(L.phone
      ? `<path d="M${cx} ${cy - ex}V${cy + ex}" stroke="rgba(255,255,255,.6)"/>`
      : `<path d="M${cx - ex} ${cy}H${cx + ex}" stroke="rgba(255,255,255,.6)"/>`);
    let stale = "", cur = "", fill = "";
    const col = ["", "", ""];
    for (let i = 0; i < N; i++) {
      if (!vis[i]) continue;
      const s = sz[i], x = (px[i] - s / 2).toFixed(1), y = (py[i] - s / 2).toFixed(1), x1 = (px[i] + s / 2).toFixed(1), y1 = (py[i] + s / 2).toFixed(1);
      const r = `M${x} ${y}h${s}v${s}h${-s}z`;
      if (!st[i]) { stale += r + `M${x} ${y1}L${x1} ${y}`; continue; }
      cur += r;
      const fh = s * lvl[i];
      fill += `M${x} ${(py[i] + s / 2 - fh).toFixed(1)}h${s}v${fh.toFixed(1)}h${-s}z`;
      if (ca[i] > 0.5) col[BAND_IX[BAND_OF(score[i])]] += r;
    }
    parts.push(`<path d="${stale}" fill="none" stroke="rgba(255,255,255,.5)" stroke-width="1"/>`);
    parts.push(`<path d="${cur}" fill="none" stroke="rgba(255,255,255,.62)" stroke-width="1"/>`);
    parts.push(`<path d="${fill}" fill="#fff"/>`);
    col.forEach((d, b) => d && parts.push(`<path d="${d}" fill="${BAND_COL[b]}"/>`));
    svg.setAttribute("viewBox", `0 0 ${L.W} ${L.H}`);
    svg.setAttribute("width", String(L.W));
    svg.setAttribute("height", String(L.H));
    svg.innerHTML = parts.join("");
  }

  // ───────── counters ─────────
  function count() {
    let cur = 0, stl = 0;
    for (let i = 0; i < N; i++) {
      if (iso >= 0 && ring[i] !== iso) continue;
      if (t - born[i] < LIFE) cur++; else stl++;
    }
    curCount = cur; staleCount = stl;
    nAll.textContent = fmt(cur + stl);
    nCur.textContent = fmt(cur);
    nStale.textContent = fmt(stl);
    scopeEl.textContent = iso >= 0 ? `${NETS[iso].name} only` : "All eight networks";
  }
  function label() {
    let cur = 0;
    for (let i = 0; i < N; i++) if (t - born[i] < LIFE) cur++;
    const text = `A board of ${fmt(N)} illustrative pools on eight network rings: ${fmt(cur)} with a current reading, ${fmt(N - cur)} stale.`;
    (svg ?? canvas).setAttribute("aria-label", text);
  }

  // ───────── the reading card ─────────
  let cardBox: { x: number; y: number; w: number; h: number; cx: number; cy: number } | null = null;
  let cardStale = false;
  let cardH = 0;
  function fillCard(i: number) {
    const s = score[i], band = BAND_OF(s), f = flagBits(i);
    cPair.textContent = pair[i];
    cNet.textContent = NETS[ring[i]].name;
    cAddr.textContent = addr[i];
    cScore.textContent = String(s);
    cChip.textContent = band;
    cChip.dataset.band = band;
    cAdv.textContent = ADVICE[band];
    card.dataset.band = band;
    const rows = [
      f & 1 ? `Liquidity ${money(liq[i])}, under $10,000` : `Liquidity ${money(liq[i])}`,
      f & 2 ? `24h volume ${Math.round(volR[i])}× the reserve: likely wash trading` : `24h volume ${volR[i] < 1 ? volR[i].toFixed(1) : Math.round(volR[i])}× the reserve`,
      f & 4 ? `Pool ${ageWords(ageH[i])}: under an hour` : `Pool ${ageWords(ageH[i])}`,
    ];
    cFlags.innerHTML = rows.map((r, j) => `<li data-on="${f & (1 << j) ? 1 : 0}"><i></i>${r}</li>`).join("");
  }
  function setStale(on: boolean) {
    cardStale = on;
    card.dataset.state = on ? "stale" : "current";
    if (on) { cChip.textContent = "STALE"; cChip.dataset.band = "STALE"; cAdv.textContent = "No advice"; }
  }
  function openCard(i: number, mode: "hover" | "pin") {
    if (open !== i) {
      open = i;
      fillCard(i);
      setStale(t - born[i] >= LIFE);
      cardH = 0;
      const b = BAND_OF(score[i]);
      sr.textContent = cardStale
        ? `${pair[i]} on ${NETS[ring[i]].name}: stale, score withheld.`
        : `${pair[i]} on ${NETS[ring[i]].name}: ${score[i]}, ${b}. ${ADVICE[b]}.`;
    }
    openMode = mode;
    card.classList.add("bd-open");
    card.setAttribute("aria-hidden", "false");
    updateCard();
  }
  function closeCard() {
    open = -1; cardBox = null;
    card.classList.remove("bd-open");
    card.setAttribute("aria-hidden", "true");
    if (poster) return;
  }
  function updateCard() {
    if (open < 0) return;
    const age = t - born[open];
    const stale = age >= LIFE;
    if (stale !== cardStale) { if (!stale) fillCard(open); setStale(stale); cardH = 0; }
    cExp.textContent = stale ? `Stale for ${clock((age - LIFE) * SPEED)}` : `Expires in ${clock((LIFE - age) * SPEED)}`;
    cBar.style.transform = `scaleX(${stale ? 0 : 1 - age / LIFE})`;
    if (L.phone) { cardBox = null; card.style.transform = ""; return; }
    const w = 272;
    if (!cardH) cardH = card.offsetHeight || 280;
    const gap = 26;
    const x = px[open], y = py[open];
    // open outward, away from the readout at the dial's centre, when there is room
    const right = x + gap, leftSide = x - gap - w;
    const fitsR = right + w <= L.W - 4, fitsL = leftSide >= 4;
    let left = x >= L.cx ? (fitsR ? right : leftSide) : (fitsL ? leftSide : right);
    if (!fitsR && !fitsL) left = Math.max(4, L.W - w - 4);
    // keep the card above the baseline, where the network labels and "Read the next pool" sit
    const floor = Math.min(L.H, L.cy - 8) - cardH;
    let top = Math.max(6, Math.min(floor, y - cardH / 2));
    // never cover the pool counts at the dial's centre: try the other side, then lift the card above them
    const ro = readout.getBoundingClientRect(), so = stage.getBoundingClientRect();
    const R = { l: ro.left - so.left - 8, r: ro.right - so.left + 8, t: ro.top - so.top - 8 };
    const hits = (lx: number, ty: number) => lx < R.r && lx + w > R.l && ty + cardH > R.t;
    if (hits(left, top)) {
      const other = left === right ? leftSide : right;
      if (other >= 4 && other + w <= L.W - 4 && !hits(other, top)) left = other;
      else top = Math.max(6, R.t - cardH);
    }
    const ey = Math.max(top + 18, Math.min(top + cardH - 18, y));
    cardBox = { x: left, y: top, w, h: cardH, cx: left > x ? left : left + w, cy: ey };
    card.style.transform = `translate(${Math.round(left)}px,${Math.round(top)}px)`;
  }

  // ───────── input ─────────
  const surface = (svg ?? canvas) as HTMLElement | SVGSVGElement;
  function nearest(x: number, y: number, maxD: number): number {
    let best = -1, bd = maxD * maxD;
    for (let i = 0; i < N; i++) {
      if (!vis[i] || (iso >= 0 && ring[i] !== iso)) continue;
      const dx = px[i] - x, dy = py[i] - y, d = dx * dx + dy * dy;
      if (d < bd) { bd = d; best = i; }
    }
    return best;
  }
  function ringAt(x: number, y: number): number {
    const r = Math.hypot(x - L.cx, y - L.cy);
    const k = Math.floor((r - L.rIn) / L.band);
    const side = L.phone ? x >= L.cx : y <= L.cy;
    return side && k >= 0 && k < 8 ? k : -1;
  }
  function hoverPick() {
    if (!lensOn) return;
    let i = nearest(mx, my, 11);
    if (i < 0 && open >= 0 && openMode === "hover" && Math.hypot(px[open] - mx, py[open] - my) < 14) i = open;
    if (i >= 0) { lastNear = t; if (i !== open || openMode !== "pin") openCard(i, "hover"); }
    else if (open >= 0 && openMode === "hover" && t - lastNear > 0.3) closeCard();
    const k = ringAt(mx, my);
    if (k !== nearRing) {
      labels.forEach((b, j) => b.classList.toggle("bd-near", j === k));
      nearRing = k;
    }
  }
  const local = (e: PointerEvent) => {
    const r = stage.getBoundingClientRect();
    return [e.clientX - r.left, e.clientY - r.top];
  };
  let drag: { id: number; a: number; x: number; y: number; moved: boolean; lt: number } | null = null;
  const angleAt = (x: number, y: number) => Math.atan2(y - L.cy, x - L.cx);
  surface.addEventListener("pointermove", (ev) => {
    const e = ev as PointerEvent;
    const [x, y] = local(e);
    if (drag && e.pointerId === drag.id) {
      if (!drag.moved && Math.hypot(x - drag.x, y - drag.y) > 6) drag.moved = true;
      if (drag.moved) {
        let d = angleAt(x, y) - drag.a;
        if (d > PI) d -= 2 * PI; if (d < -PI) d += 2 * PI;
        drag.a += d;
        dragOff += d;
        const now = performance.now();
        dragVel = d / Math.max(0.008, (now - drag.lt) / 1000);
        drag.lt = now;
        if (poster) { compute(); drawPoster(); }
      }
    }
    if (e.pointerType === "mouse") {
      finePointer = true;
      mx = x; my = y; lensOn = !drag?.moved;
      stage.classList.add("bd-lens");
      if (poster) { if (!drag?.moved) hoverPick(); }
    }
  });
  surface.addEventListener("pointerleave", (ev) => {
    if ((ev as PointerEvent).pointerType !== "mouse") return;
    lensOn = false; mx = my = -1e4;
    stage.classList.remove("bd-lens");
    labels.forEach((b) => b.classList.remove("bd-near")); nearRing = -1;
    if (openMode === "hover") closeCard();
  });
  surface.addEventListener("pointerdown", (ev) => {
    const e = ev as PointerEvent;
    const [x, y] = local(e);
    drag = { id: e.pointerId, a: angleAt(x, y), x, y, moved: false, lt: performance.now() };
    dragVel = 0;
  });
  const endDrag = (ev: Event) => {
    const e = ev as PointerEvent;
    if (!drag || e.pointerId !== drag.id) return;
    const tap = !drag.moved && ev.type === "pointerup";
    if (performance.now() - drag.lt > 80) dragVel = 0;
    if (poster) dragVel = 0;
    drag = null;
    if (tap && e.pointerType !== "mouse") {
      const [x, y] = local(e);
      const i = nearest(x, y, 18);
      if (i >= 0 && i !== open) openCard(i, "pin"); else closeCard();
    }
    if (tap && e.pointerType === "mouse") {
      const [x, y] = local(e);
      const i = nearest(x, y, 11);
      if (i >= 0) openCard(i, "pin"); else if (openMode === "pin") closeCard();
    }
  };
  surface.addEventListener("pointerup", endDrag);
  surface.addEventListener("pointercancel", endDrag);
  q<HTMLButtonElement>(".bd-close").addEventListener("click", closeCard);
  // on the phone the sheet covers "Read the next pool", so the sheet carries its own
  q<HTMLButtonElement>(".bd-c-next").addEventListener("click", () => nextBtn.click());

  function setIso(k: number) {
    iso = k;
    labels.forEach((b, j) => {
      b.classList.toggle("bd-on", j === k);
      b.setAttribute("aria-pressed", String(j === isoPinned));
    });
    stage.classList.toggle("bd-isolated", k >= 0);
    if (open >= 0 && k >= 0 && ring[open] !== k) closeCard();
    count();
    if (poster) drawPoster();
  }

  labels.forEach((b, k) => {
    b.addEventListener("pointerenter", (e) => { if (e.pointerType === "mouse") { hoverK = k; setIso(k); } });
    b.addEventListener("pointerleave", (e) => { if (e.pointerType === "mouse") { hoverK = -1; setIso(isoPinned); } });
    b.addEventListener("focus", () => setIso(k));
    b.addEventListener("blur", () => setIso(isoPinned));
    b.addEventListener("click", () => { isoPinned = isoPinned === k ? -1 : k; setIso(isoPinned >= 0 ? isoPinned : hoverK); });
  });
  let nextCursor = 0;
  let hoverK = -1;
  nextBtn.addEventListener("click", () => {
    // the freshest visible reading not shown yet, inside the isolated network if any
    let best = -1, bestAge = 1e9;
    for (let a = 0; a < N; a++) {
      const i = (nextCursor + a) % N;
      if (!vis[i] || i === open || (iso >= 0 && ring[i] !== iso)) continue;
      const age = t - born[i];
      if (age < bestAge) { bestAge = age; best = i; }
    }
    if (best < 0) return;
    nextCursor = (best + 37) % N;
    openCard(best, "pin");
  });
  stage.addEventListener("keydown", (e) => { if (e.key === "Escape" && open >= 0) { closeCard(); nextBtn.focus(); } });

  // ───────── loop ─────────
  let raf = 0, last = 0, visible = false, lastCount = -1, lastLabel = -10;
  function frame(now: number) {
    const dt = Math.min(0.05, (now - last) / 1000);
    last = now;
    step(dt);
    compute();
    if (lensOn) hoverPick();
    updateCard();
    draw();
    if (t - lastCount > 0.25) { count(); lastCount = t; }
    if (t - lastLabel > 5) { label(); lastLabel = t; }
    raf = requestAnimationFrame(frame);
  }
  function run() {
    const want = visible && !document.hidden && !poster;
    if (want && !raf) { last = performance.now(); raf = requestAnimationFrame(frame); }
    if (!want && raf) { cancelAnimationFrame(raf); raf = 0; }
  }
  new IntersectionObserver((es) => { visible = es[0].isIntersecting; run(); }, { rootMargin: "120px 0px" }).observe(stage);
  document.addEventListener("visibilitychange", run);
  let rq = 0;
  new ResizeObserver(() => { cancelAnimationFrame(rq); rq = requestAnimationFrame(() => { resize(); updateCard(); }); }).observe(stage);

  resize();
  count();
  label();

  if (import.meta.env.DEV) {
    (stage as unknown as { __bd: unknown }).__bd = {
      find: (pred: string) => {
        for (let i = 0; i < N; i++) {
          if (!vis[i] || (iso >= 0 && ring[i] !== iso)) continue;
          if (!L.phone && (px[i] < 340 || px[i] > L.W - 340)) continue;
          if (L.phone && py[i] > L.H - 330) continue;
          const age = t - born[i];
          if (pred === "fresh" && age < 0.6) return [px[i], py[i]];
          if (pred === "stale" && age >= LIFE) return [px[i], py[i]];
          if (pred === "current" && age > 4 && age < LIFE * 0.6) return [px[i], py[i]];
        }
        return null;
      },
      layout: () => L,
    };
  }
}
