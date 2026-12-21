import { $, $$, reducedMotion, watchVisible } from "./lib";

/** Beat 4: the agent calls get_pool_status twice; a fresh reading lets it swap, a stale one makes it decline. */
export function initAgents() {
  const section = $("#agents");
  const log = $("#ag-in");
  const items = [...log.children] as HTMLElement[];
  const cards = Object.fromEntries($$(".ag-card").map((c) => [c.dataset.card!, c]));
  const RM = reducedMotion();
  let timers: number[] = [];
  let running = false, visible = false;

  function flip(change: () => void, dur = 550) {
    const before = log.getBoundingClientRect().top;
    change();
    const d = before - log.getBoundingClientRect().top;
    if (d && !RM) {
      log.style.transition = "none";
      log.style.transform = `translateY(${d}px)`;
      void log.offsetWidth;
      log.style.transition = `transform ${dur}ms cubic-bezier(.2,.7,.2,1)`;
      log.style.transform = "none";
    }
  }
  function reset() {
    timers.forEach((t) => { clearTimeout(t); clearInterval(t); });
    timers = [];
    items.forEach((it) => { it.classList.remove("is-on", "done", "now"); $$("span", it).forEach((s) => it.matches("pre") && s.classList.remove("is-on")); });
    Object.values(cards).forEach((c) => (c.dataset.state = "idle"));
    log.style.transform = "none";
  }
  function markCallDone(upTo: HTMLElement) {
    let prev = upTo.previousElementSibling as HTMLElement | null;
    while (prev && !prev.classList.contains("ag-call")) prev = prev.previousElementSibling as HTMLElement | null;
    prev?.classList.add("done");
  }
  function show(it: HTMLElement) {
    if (it.matches("pre")) {
      markCallDone(it);
      flip(() => it.classList.add("is-on"), 400);
      const lines = $$("span", it).filter((s) => s.parentElement === it);
      let i = 0;
      const id = window.setInterval(() => {
        if (i >= lines.length) {
          clearInterval(id);
          const c = cards[it.dataset.card!]; if (c) c.dataset.state = "read";
          return;
        }
        flip(() => lines[i++].classList.add("is-on"), 300);
      }, 70);
      timers.push(id);
    } else {
      flip(() => it.classList.add("is-on"));
    }
    if (it.dataset.decide) { const c = cards[it.dataset.decide]; if (c) c.dataset.state = "decided"; }
  }
  /**
   * Scrolling in, the first exchange (fresh reading, swap) is already on the page and the
   * replay picks up at the second request, so the panel never opens on an empty log.
   * Replay plays the whole conversation from the top.
   */
  const RESUME_AT = 5900, LEAD = 500;
  function play(fromStart = false) {
    reset(); running = true;
    const skip = fromStart ? 0 : RESUME_AT - LEAD;
    for (const it of items) {
      const t = Number(it.dataset.t ?? 0);
      if (!fromStart && t < RESUME_AT) {
        it.classList.add("is-on", "done", "now");
        if (it.matches("pre")) $$("span", it).forEach((s) => s.classList.add("is-on"));
        const c = cards[it.dataset.card ?? ""]; if (c && c.dataset.state === "idle") c.dataset.state = "read";
        if (it.dataset.decide) { const d = cards[it.dataset.decide]; if (d) d.dataset.state = "decided"; }
      } else timers.push(window.setTimeout(() => show(it), t - skip));
    }
    timers.push(window.setTimeout(() => (running = false), 9800 - skip));
    timers.push(window.setTimeout(() => { if (visible) play(); else running = false; }, 17000 - skip));
  }
  function still() {
    reset();
    items.forEach((it) => { it.classList.add("is-on", "done"); $$("span", it).forEach((s) => s.classList.add("is-on")); });
    Object.values(cards).forEach((c) => (c.dataset.state = "decided"));
  }

  $("#ag-replay").addEventListener("click", () => (RM ? still() : play(true)));
  if (RM) { still(); return; }
  watchVisible(section, (on) => {
    visible = on;
    if (on && !running) play();
  }, 0.25);
}
