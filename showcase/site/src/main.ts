import "@fontsource-variable/archivo/wdth.css";
import "@fontsource/ibm-plex-mono/400.css";
import "@fontsource/ibm-plex-mono/500.css";
import "./tokens.css";
import "./base.css";
import "./hero.css";
import "./onenumber.css";
import "./token.css";
import "./alerts.css";
import "./check.css";
import "./board.css";
import { mountBoard } from "./board";
import { initChrome } from "./chrome";
import { initHero } from "./hero";
import { initOneNumber } from "./onenumber";
import { initToken } from "./token";
import { initAlerts } from "./alerts";
import { initCheck } from "./check";
import { initFooter } from "./footer";
import { $, whenNear } from "./lib";
// @ts-ignore: the studio adapter is plain JS
import { startActions } from "./actions.js";

declare global { interface Window { __rcFailsafe?: number } }
clearTimeout(window.__rcFailsafe);

startActions({ mode: "demo" });
// The live board is the Rails dashboard. It exists when this page is the app's
// landing page (build:app), or when the showcase runs beside it on this machine.
if (import.meta.env.VITE_BOARD_URL || ["localhost", "127.0.0.1"].includes(location.hostname)) {
  document.querySelectorAll<HTMLElement>("[data-local]").forEach((el) => (el.hidden = false));
  document.querySelectorAll<HTMLElement>("[data-public]").forEach((el) => (el.hidden = true));
}
initChrome();
initHero(() => {});
initOneNumber();
initToken();
initAlerts();
initCheck();
initFooter();

const stage = $(".bd-stage");
whenNear(stage, () => mountBoard(stage), "300px 0px");
