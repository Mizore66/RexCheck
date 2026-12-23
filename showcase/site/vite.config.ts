import { defineConfig, type Plugin } from "vite";

// Two builds share this file:
//   pnpm build      the standalone preview (any static host, e.g. the Cloudflare Worker)
//   pnpm build:app  the landing page of the Rails app: assets under /landing/,
//                   written to public/landing/ for Rails to serve at "/", with the
//                   "Open the live board" links pointing at the dashboard.
const board = process.env.VITE_BOARD_URL;
const site = (process.env.VITE_SITE_URL || "").replace(/\/$/, "");

function inApp(): Plugin {
  return {
    name: "rexcheck-in-app",
    transformIndexHtml(html) {
      let out = html
        .replaceAll('href="http://localhost:3000"', `href="${board}"`)
        .replaceAll('<b>"http://localhost:3000"</b>', `<b>"${site || "https://your-rexcheck-host"}"</b>`)
        .replace(/\s*<meta name="robots"[^>]*>/, "");
      if (site) {
        out = out.replaceAll("https://rexcheck.kaizhe.dev", site);
      } else {
        out = out.replace(/\s*<link rel="canonical"[^>]*>/, "").replace(/\s*<meta property="og:url"[^>]*>/, "");
      }
      return out;
    },
  };
}

export default defineConfig(
  board
    ? { base: "/landing/", plugins: [inApp()], build: { outDir: "../../public/landing", emptyOutDir: true } }
    : {}
);
