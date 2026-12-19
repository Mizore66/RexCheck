import { Controller } from "@hotwired/stimulus"

// Light or dark theme. With no saved choice the page follows the system
// setting through CSS. A choice is kept in a cookie so the server can render
// the right theme on the next request, with no flash.
export default class extends Controller {
  connect() {
    this.label()
  }

  toggle() {
    const next = this.current() === "dark" ? "light" : "dark"
    document.documentElement.dataset.theme = next
    document.cookie = `rexcheck_theme=${next}; path=/; max-age=31536000; SameSite=Lax`
    this.label()
  }

  current() {
    const chosen = document.documentElement.dataset.theme
    if (chosen === "light" || chosen === "dark") return chosen
    return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light"
  }

  label() {
    const other = this.current() === "dark" ? "light" : "dark"
    this.element.setAttribute("aria-label", `Switch to ${other} theme`)
    this.element.setAttribute("title", `Switch to ${other} theme`)
  }
}
