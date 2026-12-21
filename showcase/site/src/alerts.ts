import { $, $$, BAND_VAR, band, hash, reducedMotion, watchVisible } from "./lib";

/**
 * Beat 6: alerts. An illustrative pool is replayed one reading at a time, and each reading goes through a port of
 * Alerts::Detector (four rules) and Alerts::Recorder's cooldown, with the thresholds in config/alert_rules.yml.
 * Nothing here is scripted: what fires, what is held and what each alert says all come out of the rules.
 */
type Sev = "warning" | "critical";
type Kind = "liquidity_drop" | "price_move" | "went_quiet" | "health_downgrade";
type Reading = { t: number; liq: number; price: number; m30: number; h24: number; score: number };
type Candidate = { kind: Kind; severity: Sev; title: string; detail: string; metrics: Record<string, number | string> };
type Alert = Candidate & { t: number; held: boolean; holds: number[] };

const RULES = {
  cooldown: 30,
  liquidity_drop: { window: 60, minPeak: 5000, warning: 25, critical: 50 },
  price_move: { window: 60, warning: 20, critical: 40 },
  went_quiet: { minTradesPerHour: 12 },
};
const SEV_RANK: Record<Sev, number> = { warning: 0, critical: 1 };
const BAND_RANK = { SAFE: 0, WARNING: 1, DANGER: 2 } as const;

/** RUG / WETH on Base, one reading every 3 minutes for an hour. Illustrative. */
// [minute, liquidity $, price $, trades in 30 min, trades in 24 h, score]
const SERIES: Reading[] = ([
  [0, 249800, 0.04101, 41, 905, 83], [3, 251300, 0.04122, 38, 907, 84], [6, 250400, 0.04109, 44, 910, 83],
  [9, 252100, 0.04131, 40, 912, 84], [12, 251000, 0.04118, 37, 913, 83], [15, 250600, 0.04126, 42, 915, 83],
  [18, 251900, 0.04140, 39, 917, 84], [21, 249300, 0.04096, 35, 918, 82], [24, 238200, 0.04048, 31, 919, 81],
  [27, 214600, 0.03912, 27, 921, 76], [30, 181400, 0.03760, 24, 923, 71], [33, 170200, 0.03544, 19, 924, 66],
  [36, 158900, 0.03186, 14, 925, 58], [39, 92300, 0.02713, 11, 926, 41], [42, 66800, 0.02013, 7, 927, 33],
  [45, 41000, 0.01942, 4, 927, 27], [48, 40700, 0.01935, 0, 927, 24], [51, 40900, 0.01930, 0, 927, 23],
  [54, 40600, 0.01928, 0, 927, 22], [57, 40800, 0.01931, 0, 927, 22], [60, 40800, 0.01930, 0, 927, 22],
] as const).map(([t, liq, price, m30, h24, score]) => ({ t, liq, price, m30, h24, score }));

const usd = (v: number) => "$" + Math.round(v).toLocaleString("en-US");
const short = (v: number) => (v >= 1e6 ? "$" + (v / 1e6).toFixed(1) + "M" : "$" + Math.round(v / 1e3) + "K");
const price = (v: number) => (v < 1 ? "$" + Number(v.toPrecision(4)) : "$" + v.toFixed(2));
const pct = (v: number) => Math.round(v) + "%";
const mins = (a: number, b: number) => { const m = Math.round(b - a); return m < 1 ? "under a minute" : m === 1 ? "1 minute" : `${m} minutes`; };
const grade = (v: number, w: number, c: number): Sev | null => (v >= c ? "critical" : v >= w ? "warning" : null);
const clock = (t: number) => `${12 + Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`;

/** Alerts::Detector.call: the newest reading against the earlier ones. */
function detect(scan: Reading, history: Reading[]): Candidate[] {
  if (!history.length) return [];
  const within = (m: number) => history.filter((r) => r.t >= scan.t - m);
  const out: Candidate[] = [];

  const L = RULES.liquidity_drop, lw = within(L.window);
  if (lw.length) {
    const peak = lw.reduce((a, b) => (b.liq > a.liq ? b : a));
    if (peak.liq >= L.minPeak) {
      const drop = ((peak.liq - scan.liq) / peak.liq) * 100, severity = grade(drop, L.warning, L.critical);
      if (severity) out.push({
        kind: "liquidity_drop", severity, title: severity === "critical" ? "Liquidity pulled" : "Liquidity falling",
        detail: `Liquidity fell ${pct(drop)} from ${usd(peak.liq)} to ${usd(scan.liq)} in ${mins(peak.t, scan.t)}.`,
        metrics: { drop_pct: +drop.toFixed(1), from_usd: peak.liq, to_usd: scan.liq, window_minutes: L.window },
      });
    }
  }

  const P = RULES.price_move, pw = within(P.window).filter((r) => r.price > 0);
  if (pw.length) {
    const high = pw.reduce((a, b) => (b.price > a.price ? b : a)), low = pw.reduce((a, b) => (b.price < a.price ? b : a));
    const fall = ((high.price - scan.price) / high.price) * 100, rise = ((scan.price - low.price) / low.price) * 100;
    const [dir, move, ref] = fall >= rise ? (["down", fall, high] as const) : (["up", rise, low] as const);
    const severity = grade(move, P.warning, P.critical);
    if (severity) out.push({
      kind: "price_move", severity, title: dir === "down" ? "Price crashing" : "Price spiking",
      detail: `Price ${dir === "down" ? "fell" : "rose"} ${pct(move)} from ${price(ref.price)} to ${price(scan.price)} in ${mins(ref.t, scan.t)}.`,
      metrics: { direction: dir, move_pct: +move.toFixed(1), from_usd: ref.price, to_usd: scan.price, window_minutes: P.window },
    });
  }

  const prev = history[history.length - 1];
  if (scan.m30 === 0 && prev.m30 > 0) {
    const hourly = (scan.h24 || prev.h24) / 24;
    if (hourly >= RULES.went_quiet.minTradesPerHour) out.push({
      kind: "went_quiet", severity: "warning", title: "Trading stopped",
      detail: `No trades in the last 30 minutes, after about ${Math.round(hourly)} trades an hour over the past day.`,
      metrics: { trades_m30: 0, trades_per_hour_24h: +hourly.toFixed(1) },
    });
  }

  const before = band(prev.score), after = band(scan.score);
  if (BAND_RANK[after] > BAND_RANK[before]) out.push({
    kind: "health_downgrade", severity: after === "DANGER" ? "critical" : "warning", title: `Health score now ${after}`,
    detail: `Health score dropped from ${prev.score} (${before}) to ${scan.score} (${after}).`,
    metrics: { from_score: prev.score, to_score: scan.score, from_band: before, to_band: after },
  });
  return out;
}

/** Every alert the hour raises, with Alerts::Recorder's cooldown deciding which are held. */
const ALERTS: Alert[] = (() => {
  const recorded: Alert[] = [], all: Alert[] = [];
  SERIES.forEach((scan, i) => {
    const history = SERIES.slice(0, i).filter((r) => r.t >= scan.t - 65);
    for (const c of detect(scan, history)) {
      const last = recorded.filter((a) => a.kind === c.kind && a.t >= scan.t - RULES.cooldown).at(-1);
      const held = !!last && SEV_RANK[c.severity] <= SEV_RANK[last.severity];
      const a: Alert = { ...c, t: scan.t, held, holds: [] };
      if (held) last.holds.push(scan.t); else recorded.push(a);
      all.push(a);
    }
  });
  return all;
})();

export function initAlerts() {
  const section = $("#alerts");
  const RM = reducedMotion();
  const words = Object.fromEntries($$("#al-lex dt").map((dt) => [dt.textContent!.trim(), dt.nextElementSibling!.textContent!.trim()]));
  const word = (k: string) => words[k] ?? k;
  const feed = $("#al-feed"), tpl = $<HTMLTemplateElement>("#al-item-t");
  const msg = $("#al-msg"), live = $("#al-live");
  const svg = { liq: $("#al-liq"), price: $("#al-price"), peak: $("#al-peak"), marks: $("#al-marks") };
  const v = { liq: $("#al-v-liq"), price: $("#al-v-price"), score: $("#al-v-score"), clock: $("#al-clock"), peakT: $("#al-peak-t") };
  const bandsEl = $("#al-bands"), rules = $$<HTMLElement>(".al-rules li");
  let channel = "telegram", minSev: Sev = "warning";
  let step = 0, timer = 0, visible = false, running = false, lastMsg: Alert | null = null;

  // chart geometry: 600 × 190 viewBox, the lines in the top 150, liquidity and price each on their own scale
  const W = 600, TOP = 14, H = 150;
  const x = (t: number) => (t / 60) * W;
  const yL = (l: number) => TOP + H - (l / 270000) * H;
  const yP = (p: number) => TOP + H - (p / 0.045) * H;
  const path = (pts: Reading[], y: (r: Reading) => number) => pts.map((r, i) => `${i ? "L" : "M"}${x(r.t).toFixed(1)},${y(r).toFixed(1)}`).join("");

  const sent = (a: Alert) => !a.held && SEV_RANK[a.severity] >= SEV_RANK[minSev];

  function paintMessage() {
    const shown = ALERTS.filter((a) => a.t <= SERIES[step].t && sent(a));
    const a = shown.at(-1);
    msg.dataset.ch = channel;
    msg.dataset.empty = a ? "0" : "1";
    $("#al-sent").textContent = String(shown.length);
    $("#al-held").textContent = String(ALERTS.filter((x) => x.t <= SERIES[step].t && x.held).length);
    if (!a) { lastMsg = null; return; }
    if (a !== lastMsg && running) { msg.classList.remove("arrive"); void msg.offsetWidth; msg.classList.add("arrive"); }
    lastMsg = a;
    msg.dataset.sev = a.severity;
    $(".al-tg-title", msg).textContent = a.title;
    $(".al-tg-detail", msg).textContent = a.detail;
    const ts = 1780315200 + a.t * 60;
    $("#al-wh-ts").textContent = String(ts);
    $("#al-wh-sig").textContent = (hash(a.kind + ts).toString(16) + hash(a.title + ts).toString(16)).slice(0, 12) + "…";
    $("#al-wh-kind").textContent = a.kind;
    $("#al-wh-sev").textContent = a.severity;
    $("#al-wh-title").textContent = a.title;
    $("#al-wh-metrics").textContent = "{\n" + Object.entries(a.metrics).map(([k, val]) => `      "${k}": ${JSON.stringify(val)}`).join(",\n") + " }";
  }

  function paintFeed() {
    const now = SERIES[step].t;
    // A held repeat is never recorded, so it gets no row: the alert it repeats counts it instead.
    feed.replaceChildren(...ALERTS.filter((a) => a.t <= now && !a.held).reverse().map((a) => {
      const li = (tpl.content.cloneNode(true) as DocumentFragment).firstElementChild as HTMLElement;
      li.dataset.sev = a.severity;
      li.dataset.sent = sent(a) ? "1" : "0";
      $(".al-title b", li).textContent = a.title;
      $(".al-sevw", li).textContent = word(a.severity);
      $(".al-detail", li).textContent = a.detail;
      $("time", li).textContent = clock(a.t);
      const holds = a.holds.filter((t) => t <= now).length;
      $("em", li).textContent = (sent(a) ? word("sent") : word("below")) + (holds ? ` · ${word("held").replace("{n}", String(holds)).replace("{s}", holds === 1 ? "" : "s")}` : "");
      if (a.t === now && running) li.classList.add("new");
      return li;
    }));
  }

  function paint() {
    const now = SERIES[step], seen = SERIES.slice(0, step + 1);
    svg.liq.setAttribute("d", path(seen, (r) => yL(r.liq)));
    svg.price.setAttribute("d", path(seen, (r) => yP(r.price)));
    const peak = Math.max(...seen.filter((r) => r.t >= now.t - 60).map((r) => r.liq));
    const py = yL(peak).toFixed(1);
    svg.peak.setAttribute("y1", py); svg.peak.setAttribute("y2", py);
    v.peakT.style.top = `${(+py / 190) * 100}%`;
    v.peakT.textContent = `1-hour peak ${short(peak)}`;
    svg.marks.replaceChildren(...ALERTS.filter((a) => a.t <= now.t && !a.held).map((a) => {
      const g = document.createElementNS("http://www.w3.org/2000/svg", "line");
      g.setAttribute("x1", String(x(a.t))); g.setAttribute("x2", String(x(a.t)));
      g.setAttribute("y1", "0"); g.setAttribute("y2", String(TOP + H));
      g.setAttribute("class", `al-mark ${a.severity}${sent(a) ? "" : " quiet"}`);
      return g;
    }));
    bandsEl.replaceChildren(...seen.map((r) => {
      const i = document.createElement("i");
      i.style.setProperty("--c", BAND_VAR[band(r.score)]);
      return i;
    }));
    bandsEl.style.setProperty("--n", String(SERIES.length));
    v.liq.textContent = short(now.liq); v.price.textContent = price(now.price); v.score.textContent = String(now.score);
    v.clock.textContent = clock(now.t);
    const fired = ALERTS.filter((a) => a.t === now.t && !a.held);
    rules.forEach((r) => {
      const hit = fired.find((a) => a.kind === r.dataset.kind);
      r.dataset.hit = hit ? hit.severity : "";
      if (hit && running) { r.classList.remove("ping"); void r.offsetWidth; r.classList.add("ping"); }
    });
    if (running) {
      const out = fired.filter(sent);
      if (out.length) live.textContent = out.map((a) => `${a.title}. ${a.detail}`).join(" ");
    }
    paintFeed();
    paintMessage();
  }

  /** Scrolling in, the calm first 20 minutes are already drawn; replay starts from the top. */
  const RESUME = 7, STEP_MS = 1150, HOLD_MS = 7000;
  function play(from = RESUME) {
    clearTimeout(timer); running = true; step = from; paint();
    const next = () => {
      if (step < SERIES.length - 1) { step++; paint(); timer = window.setTimeout(next, STEP_MS); }
      else { running = false; timer = window.setTimeout(() => { if (visible) play(); }, HOLD_MS); }
    };
    timer = window.setTimeout(next, STEP_MS);
  }
  function still() { clearTimeout(timer); running = false; step = SERIES.length - 1; paint(); }

  for (const b of $$<HTMLButtonElement>(".al-seg button", section)) {
    b.addEventListener("click", () => {
      $$<HTMLButtonElement>("button", b.parentElement!).forEach((o) => o.setAttribute("aria-pressed", String(o === b)));
      if (b.dataset.ch) channel = b.dataset.ch;
      if (b.dataset.min) minSev = b.dataset.min as Sev;
      const was = running; running = false; paint(); running = was;
    });
  }
  $("#al-replay").addEventListener("click", () => (RM ? still() : play(0)));

  step = RESUME; paint();
  if (RM) { still(); return; }
  watchVisible(section, (on) => {
    visible = on;
    if (on && !running) play();
    else if (!on) { clearTimeout(timer); running = false; }
  }, 0.25);
}
