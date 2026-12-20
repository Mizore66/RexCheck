import { Controller } from "@hotwired/stimulus"

// Reloads a turbo-frame on a timer, paused while the tab is hidden.
export default class extends Controller {
  static values = { url: String, every: { type: Number, default: 15 } }

  connect() {
    this.timer = setInterval(() => this.reload(), this.everyValue * 1000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  reload() {
    if (document.hidden) return
    if (this.element.getAttribute("src") !== this.urlValue) {
      this.element.setAttribute("src", this.urlValue)
    } else {
      this.element.reload()
    }
  }
}
