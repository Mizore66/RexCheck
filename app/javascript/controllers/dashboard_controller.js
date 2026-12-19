import { Controller } from "@hotwired/stimulus"

// Pool list tabs and the pool map readout. Styling follows aria-selected,
// so this controller only moves state; the CSS draws it.
export default class extends Controller {
  static targets = ["tab", "panel", "readout"]

  connect() {
    const fromHash = window.location.hash.replace(/^#/, "")
    if (fromHash && this.tabTargets.some((tab) => tab.dataset.dashboardTabParam === fromHash)) {
      this.select(fromHash)
    }
  }

  showTab(event) {
    const id = event.params.tab
    this.select(id)
    const url = new URL(window.location.href)
    url.hash = id === "live" ? "" : id
    window.history.replaceState(window.history.state, "", url)
  }

  moveTab(event) {
    const keys = { ArrowRight: 1, ArrowLeft: -1, Home: "first", End: "last" }
    if (!(event.key in keys)) return
    event.preventDefault()
    const tabs = this.tabTargets
    const current = tabs.findIndex((tab) => tab.getAttribute("aria-selected") === "true")
    let next = keys[event.key]
    if (next === "first") next = 0
    else if (next === "last") next = tabs.length - 1
    else next = (current + next + tabs.length) % tabs.length
    tabs[next].focus()
    tabs[next].click()
  }

  select(id) {
    this.panelTargets.forEach((panel) => {
      panel.classList.toggle("hidden", panel.dataset.dashboardPanelId !== id)
    })
    this.tabTargets.forEach((tab) => {
      const active = tab.dataset.dashboardTabParam === id
      tab.setAttribute("aria-selected", active ? "true" : "false")
      tab.tabIndex = active ? 0 : -1
    })
  }

  // Copies the hovered tile's details into the readout under the map.
  inspect(event) {
    const tile = event.target.closest("[data-surface='heatmap']")
    if (!tile || !this.hasReadoutTarget || tile === this.activeTile) return
    const tip = tile.querySelector(".tile__tip")
    if (!tip) return
    if (this.activeTile) delete this.activeTile.dataset.active
    this.activeTile = tile
    tile.dataset.active = ""
    this.readoutTarget.replaceChildren(...[...tip.children].map((child) => child.cloneNode(true)))
  }
}
