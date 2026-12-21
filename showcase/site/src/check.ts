import { $, $$, BAND_VAR, advice, band, fmt, flagsFor, hash, lex, reducedMotion, watchVisible } from "./lib";

/** Beat 6: check a pool (simulated lookup, real-shaped reading) and connect your agent. */
const EVM = /^0x[0-9a-fA-F]{40}$/;
const SOL = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;
const PAIRS: Record<string, string[]> = {
  eth: ["PEPE / WETH", "LINK / WETH", "MOG / WETH", "UNI / USDC"],
  solana: ["BONK / SOL", "WIF / SOL", "JUP / USDC", "POPCAT / SOL"],
  base: ["BRETT / WETH", "DEGEN / WETH", "AERO / USDC", "TOSHI / WETH"],
  arbitrum: ["ARB / USDC", "GMX / WETH", "MAGIC / WETH", "PENDLE / WETH"],
  polygon_pos: ["POL / USDC", "QUICK / WETH", "AAVE / WETH", "LINK / POL"],
  bsc: ["CAKE / WBNB", "XVS / USDT", "FLOKI / WBNB", "BAKE / WBNB"],
  avalanche: ["JOE / WAVAX", "COQ / WAVAX", "QI / USDC", "PNG / WAVAX"],
  optimism: ["OP / USDC", "VELO / WETH", "SNX / WETH", "WLD / WETH"],
};
const EXAMPLE = "0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640";
const TTL = 180;

export function initCheck() {
  const RM = reducedMotion();
  const form = $<HTMLFormElement>("#ck-form"), addr = $<HTMLInputElement>("#ck-addr"), net = $<HTMLSelectElement>("#ck-net");
  const errs = $$("#ck-err [data-err]");
  const card = $("#ck-card"), res = $(".ck-res", card), steps = $$(".ck-steps li", card);
  const live = $("#ck-live");
  const out = {
    pair: $("#ck-pair"), netname: $("#ck-netname"), short: $("#ck-short"), score: $("#ck-score"),
    chip: $("#ck-chip"), adv: $("#ck-adv"), left: $("#ck-left"), fill: $("#ck-barfill"),
  };
  let showErrors = false, timers: number[] = [], clock = 0, expiresAt = 0, warned = false;
  const netLabel = (v = net.value) => [...net.options].find((o) => o.value === v)?.text ?? v;

  function validate(): string | null {
    const v = addr.value.trim(), n = net.value;
    if (!v) return "empty";
    if (n === "solana") { if (v.startsWith("0x")) return "mismatch"; return SOL.test(v) ? null : "sol"; }
    return EVM.test(v) ? null : "evm";
  }
  function paintError(code: string | null) {
    errs.forEach((e) => (e.hidden = e.dataset.err !== code));
    $$(".ck-err-net").forEach((b) => (b.textContent = netLabel()));
    addr.setAttribute("aria-invalid", String(!!code));
  }
  addr.addEventListener("input", () => { if (showErrors) paintError(validate()); });
  net.addEventListener("change", () => { if (showErrors) paintError(validate()); });

  function clear() { timers.forEach(clearTimeout); timers = []; clearInterval(clock); }
  /** Back to the empty card: no reading is ever left beside an error for another network. */
  function reset() {
    clear();
    card.dataset.state = "empty";
    res.classList.remove("arrive");
    steps.forEach((s) => s.classList.remove("is-on", "done"));
  }

  function lookup() {
    clear();
    const a = addr.value.trim(), n = net.value;
    card.dataset.state = "scanning";
    $$(".ck-scan-net", card).forEach((b) => (b.textContent = netLabel(n)));
    steps.forEach((s) => s.classList.remove("is-on", "done"));
    const scanMs = RM ? 700 : 1900;
    steps.forEach((s, i) => {
      timers.push(window.setTimeout(() => { s.classList.add("is-on"); steps[i - 1]?.classList.add("done"); }, (scanMs / 3) * i + 60));
    });
    timers.push(window.setTimeout(() => { steps.forEach((s) => s.classList.add("done")); }, scanMs - 120));
    timers.push(window.setTimeout(() => result(a, n), scanMs + 150));
    if (matchMedia("(max-width: 720px)").matches) card.scrollIntoView({ block: "nearest", behavior: RM ? "auto" : "smooth" });
  }

  function result(a: string, n: string) {
    const h = hash(a.toLowerCase() + n);
    const isExample = a.toLowerCase() === EXAMPLE && n === "eth";
    const score = isExample ? 88 : 6 + (h % 92);
    const pair = isExample ? "WETH / USDC" : PAIRS[n][(h >>> 8) % PAIRS[n].length];
    const b = band(score);
    out.pair.textContent = pair; out.netname.textContent = netLabel(n);
    out.short.textContent = a.length > 14 ? `${a.slice(0, 6)}…${a.slice(-4)}` : a;
    out.score.textContent = String(score);
    out.chip.dataset.band = b; out.chip.textContent = b; out.adv.textContent = advice(b);
    const f = flagsFor(score);
    for (const li of $$(".ck-flags li", card)) {
      const [on, val] = f[li.dataset.f as keyof typeof f];
      li.dataset.on = on ? "1" : "0";
      li.style.setProperty("--flagc", BAND_VAR[b]);
      li.querySelector("b")!.textContent = `${val} · ${on ? lex("raised") : lex("clear")}`;
    }
    card.dataset.state = "success";
    res.classList.remove("arrive"); void res.offsetWidth; if (!RM) res.classList.add("arrive");
    expiresAt = Date.now() + TTL * 1000; warned = false;
    live.textContent = `${pair}, ${netLabel(n)}: ${score}, ${b}, ${advice(b).toLowerCase()}. ${lex("good-for")}`;
    tick();
    clock = window.setInterval(tick, 250);
  }

  function tick() {
    const left = Math.max(0, (expiresAt - Date.now()) / 1000);
    const s = Math.ceil(left);
    out.fill.style.setProperty("--p", (left / TTL).toFixed(4));
    if (s <= 0) {
      clearInterval(clock);
      card.dataset.state = "stale";
      out.chip.dataset.band = "STALE"; out.chip.textContent = "STALE";
      out.left.textContent = lex("expired");
      live.textContent = lex("stale-check");
      return;
    }
    out.left.textContent = `${lex("expires")} ${fmt(s)}`;
    if (s <= 60 && !warned) { warned = true; live.textContent = lex("minute"); }
  }

  form.addEventListener("submit", (e) => {
    e.preventDefault();
    clear();
    showErrors = true;
    const code = validate();
    paintError(code);
    if (code) { reset(); addr.focus({ preventScroll: true }); return; }
    lookup();
  });
  $("#ck-again").addEventListener("click", () => form.requestSubmit());
  const ex = $("#ck-example");
  const runExample = () => {
    addr.value = ex.dataset.addr!; net.value = ex.dataset.net!;
    showErrors = false; paintError(null);
    form.requestSubmit();
  };
  ex.addEventListener("click", runExample);
  // The empty card is the example pool, expired: it keeps counting how long it has been stale.
  $("#ck-sample").addEventListener("click", runExample);
  if (!RM) {
    const staleFor = $("#ck-stalefor");
    let since = 41, seen = false;
    watchVisible(card, (on) => (seen = on));
    setInterval(() => { if (seen && card.dataset.state === "empty") staleFor.textContent = fmt(++since); }, 1000);
  }

  // Connect your agent: copy the MCP config.
  const copy = $<HTMLButtonElement>("[data-action=connect-agent]");
  const copyT = $(".ck-copy-t", copy), cfg = $("#ck-cfg");
  const label = copyT.textContent!;
  copy.addEventListener("click", async () => {
    const text = $$(".l", cfg).map((l) => l.textContent!.replace(/\u00a0/g, " ")).join("\n");
    let ok = false;
    try { await navigator.clipboard.writeText(text); ok = true; } catch {
      const sel = getSelection(), range = document.createRange();
      range.selectNodeContents(cfg); sel?.removeAllRanges(); sel?.addRange(range);
      try { ok = document.execCommand("copy"); } catch { ok = false; }
    }
    copyT.textContent = ok ? copyT.dataset.done! : copyT.dataset.fail!;
    copy.classList.toggle("done", ok);
    setTimeout(() => { copyT.textContent = label; copy.classList.remove("done"); }, 2400);
  });
}
