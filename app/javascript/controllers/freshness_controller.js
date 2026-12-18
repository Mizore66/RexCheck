import { Controller } from "@hotwired/stimulus"

// One timer for the whole dashboard. Rows carry expires_at from the server.
// The browser does not keep its own TTL rule.
export default class extends Controller {
  connect() {
    this.serverOffset = this.computeOffset()
    this.hiddenAt = null
    this.resyncing = false
    this.onStream = (event) => this.guardStream(event)
    this.onVisible = () => this.handleVisibility()
    this.onOnline = () => this.resyncOnce()
    this.onRender = () => this.recompute()
    document.addEventListener("turbo:before-stream-render", this.onStream)
    document.addEventListener("visibilitychange", this.onVisible)
    document.addEventListener("turbo:render", this.onRender)
    window.addEventListener("online", this.onOnline)
    this.timer = window.setInterval(() => this.recompute(), 250)
    this.recompute()
  }

  disconnect() {
    window.clearInterval(this.timer)
    document.removeEventListener("turbo:before-stream-render", this.onStream)
    document.removeEventListener("visibilitychange", this.onVisible)
    document.removeEventListener("turbo:render", this.onRender)
    window.removeEventListener("online", this.onOnline)
  }

  computeOffset() {
    const raw = this.element.dataset.serverTime
    const server = Date.parse(raw || "")
    if (Number.isNaN(server)) return 0
    return server - Date.now()
  }

  now() {
    return Date.now() + this.serverOffset
  }

  handleVisibility() {
    if (document.visibilityState === "hidden") {
      this.hiddenAt = Date.now()
      return
    }
    this.recompute()
    const hiddenFor = this.hiddenAt ? Date.now() - this.hiddenAt : 0
    if (hiddenFor > 5000) this.resyncOnce()
  }

  resyncOnce() {
    if (this.resyncing || !window.Turbo) return
    this.resyncing = true
    window.Turbo.visit(window.location.href, { action: "replace" })
  }

  recompute() {
    const now = this.now()
    this.element.querySelectorAll("[data-expires-at]").forEach((node) => {
      if (node.dataset.freshness !== "fresh") return
      const expires = Date.parse(node.dataset.expiresAt || "")
      if (Number.isNaN(expires) || now < expires) return
      this.markStale(node)
    })
    this.recomputeCounts(now)
  }

  markStale(node) {
    node.dataset.freshness = "stale"
    this.setField(node, "score", "—")
    this.setField(node, "status", "STALE")
    this.setField(node, "volume", "—")
    this.setField(node, "liquidity", "—")
    const note = node.querySelector("[data-field='note']")
    if (note) note.textContent = "Stale · not a current assessment"
    const flags = node.querySelector("[data-field='flags']")
    if (flags) {
      flags.textContent = ""
      flags.classList.add("hidden")
    }
    node.querySelectorAll("[data-field='status'], [data-field='score']").forEach((el) => {
      el.classList.remove("badge-safe", "badge-warning", "badge-danger", "score-safe", "score-warning", "score-danger", "text-emerald-400", "text-amber-400", "text-rose-500")
      el.classList.add(el.dataset.field === "score" ? "score-unknown" : "badge-unknown")
    })
    if (node.dataset.surface === "heatmap") {
      node.classList.remove("heatmap-safe", "heatmap-warning", "heatmap-danger", "heatmap-empty")
      node.classList.add("heatmap-stale")
    }
  }

  setField(node, field, value) {
    node.querySelectorAll(`[data-field='${field}']`).forEach((el) => {
      el.textContent = value
    })
  }

  recomputeCounts(now) {
    const manifestNode = document.getElementById("assessment-manifest")
    if (!manifestNode) return
    let manifest
    try {
      manifest = JSON.parse(manifestNode.textContent)
    } catch {
      return
    }
    const counts = { total: manifest.length, fresh: 0, safe: 0, warning: 0, danger: 0, stale: 0, unavailable: 0 }
    manifest.forEach((row) => {
      if (row.freshness === "fresh" && row.expires_at && now >= Date.parse(row.expires_at)) {
        row.freshness = "stale"
        row.status = null
      }
      if (row.freshness === "fresh") {
        counts.fresh += 1
        if (row.status === "SAFE") counts.safe += 1
        else if (row.status === "WARNING") counts.warning += 1
        else if (row.status === "DANGER") counts.danger += 1
      } else if (row.freshness === "stale") {
        counts.stale += 1
      } else {
        counts.unavailable += 1
      }
    })
    manifestNode.textContent = JSON.stringify(manifest)
    Object.entries(counts).forEach(([key, value]) => {
      this.element.querySelectorAll(`[data-count='${key}']`).forEach((el) => {
        el.textContent = String(value)
      })
    })
  }

  guardStream(event) {
    const stream = event.target
    if (!stream || stream.tagName !== "TURBO-STREAM") return
    const template = stream.querySelector("template")
    if (!template) return
    const incoming = template.content.querySelector("[data-pool-key]")
    if (!incoming) return

    const target = document.getElementById(stream.getAttribute("target"))
    if (target) {
      const currentAt = Date.parse(target.dataset.observedAt || "")
      const nextAt = Date.parse(incoming.dataset.observedAt || "")
      if (!Number.isNaN(currentAt) && !Number.isNaN(nextAt) && nextAt < currentAt) {
        event.preventDefault()
      }
      return
    }

    if (stream.getAttribute("action") === "replace" && incoming.dataset.surface === "live") {
      const container = document.getElementById("pools_container")
      if (!container || document.getElementById(incoming.id)) {
        event.preventDefault()
        return
      }
      event.preventDefault()
      const empty = container.querySelector("[data-empty-state]")
      if (empty) empty.remove()
      container.prepend(incoming.cloneNode(true))
    }
  }
}
