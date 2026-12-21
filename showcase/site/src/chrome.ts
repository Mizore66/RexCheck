import { $, $$, canHover, reducedMotion } from "./lib";

/** Header tone follows the section beneath it; nav marks where you are. */
function headerTone() {
  const hd = $(".hd");
  const menu = $("#menu");
  const sections = $$<HTMLElement>("main > section, .ft");
  const links = $$<HTMLAnchorElement>(".hd-nav a");
  let raf = 0;
  const update = () => {
    raf = 0;
    if (menu.classList.contains("is-on")) { hd.dataset.tone = "chalk"; return; }
    const y = 29;
    for (const s of sections) {
      const r = s.getBoundingClientRect();
      if (r.top <= y && r.bottom > y) {
        hd.dataset.tone = s.dataset.tone ?? "blue";
        links.forEach((a) => (a.hash === "#" + s.id ? a.setAttribute("aria-current", "true") : a.removeAttribute("aria-current")));
        break;
      }
    }
  };
  addEventListener("scroll", () => { if (!raf) raf = requestAnimationFrame(update); }, { passive: true });
  addEventListener("resize", update);
  update();
  return update;
}

/** Phone menu: a chalk sheet; Escape and links close it; focus returns to the button. */
function menu(onChange: () => void) {
  const btn = $<HTMLButtonElement>(".hd-menu");
  const sheet = $("#menu");
  const set = (on: boolean) => {
    sheet.classList.toggle("is-on", on);
    btn.setAttribute("aria-expanded", String(on));
    document.documentElement.classList.toggle("menu-open", on);
    sheet.toggleAttribute("inert", !on);
    onChange();
    if (on) (sheet.querySelector("a") as HTMLElement | null)?.focus({ preventScroll: true });
  };
  sheet.setAttribute("inert", "");
  btn.addEventListener("click", () => set(!sheet.classList.contains("is-on")));
  sheet.addEventListener("click", (e) => { if ((e.target as Element).closest("a")) set(false); });
  addEventListener("keydown", (e) => {
    if (e.key === "Escape" && sheet.classList.contains("is-on")) { set(false); btn.focus(); }
  });
  matchMedia("(min-width: 721px)").addEventListener("change", (e) => { if (e.matches) set(false); });
}

/** Sections reveal in place the first time they are mostly on screen. */
function reveals() {
  const targets = $$("main > section:not(#hero), .ft");
  if (!("IntersectionObserver" in window) || reducedMotion()) { targets.forEach((t) => t.classList.add("is-in")); return; }
  const io = new IntersectionObserver((es) => es.forEach((e) => {
    if (e.isIntersecting) { e.target.classList.add("is-in"); io.unobserve(e.target); }
  }), { threshold: 0.18 });
  targets.forEach((t) => io.observe(t));
}

/** Magnetic primary buttons: drift toward the pointer, settle on leave. */
function magnetic() {
  if (!canHover() || reducedMotion()) return;
  for (const el of $$("[data-magnetic]")) {
    let raf = 0, tx = 0, ty = 0;
    const apply = () => { raf = 0; el.style.transform = `translate(${tx.toFixed(2)}px, ${ty.toFixed(2)}px)`; };
    el.addEventListener("pointermove", (e) => {
      const r = el.getBoundingClientRect();
      tx = ((e.clientX - (r.left + r.width / 2)) / r.width) * 10;
      ty = ((e.clientY - (r.top + r.height / 2)) / r.height) * 8;
      el.style.transition = "transform .2s var(--ease)";
      if (!raf) raf = requestAnimationFrame(apply);
    });
    el.addEventListener("pointerleave", () => {
      tx = ty = 0; el.style.transition = "transform .6s var(--ease)"; apply();
    });
  }
}

export function initChrome() {
  const update = headerTone();
  menu(update);
  reveals();
  magnetic();
}
