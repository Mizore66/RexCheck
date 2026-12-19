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
      if (Number.isNaN(expires)) return
      if (now >= expires) {
        this.markStale(node)
        return
      }
      this.drain(node, expires, now)
    })
    this.recomputeCounts(now)
    this.recomputeToken()
    this.tickClock(now)
  }

  // Shelf life runs from observed_at to expires_at, both from the server.
  drain(node, expires, now) {
    const observed = Date.parse(node.dataset.observedAt || "")
    const span = expires - observed
    const left = Math.max(0, expires - now)
    if (!Number.isNaN(observed) && span > 0) {
      node.style.setProperty("--life", String(Math.min(1, left / span)))
    }
    const seconds = Math.ceil(left / 1000)
    const text = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
    this.setField(node, "countdown", text)
  }

  tickClock(now) {
    const clock = this.element.querySelector("[data-clock]")
    if (!clock) return
    clock.textContent = new Date(now).toISOString().slice(11, 19)
  }

  markStale(node) {
    node.dataset.freshness = "stale"
    node.style.setProperty("--life", "0")
    this.setField(node, "score", "—")
    this.setField(node, "status", "STALE")
    this.setField(node, "volume", "—")
    this.setField(node, "liquidity", "—")
    this.setField(node, "countdown", "Expired")
    node.querySelectorAll("[data-field='note']").forEach((note) => {
      note.textContent = "Stale, not a current assessment."
    })
    node.querySelectorAll("[data-field='flags']").forEach((flags) => {
      flags.textContent = ""
      flags.classList.add("hidden")
    })
    if (node.dataset.tone) node.dataset.tone = "stale"
    node.querySelectorAll("[data-tone]").forEach((el) => {
      el.dataset.tone = "stale"
    })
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
      this.element.querySelectorAll(`[data-bar='${key}']`).forEach((el) => {
        el.style.flexGrow = String(value)
      })
    })
  }

  recomputeToken() {
    const summary = this.element.querySelector("[data-token-summary]")
    if (!summary) return
    const cards = [...this.element.querySelectorAll("[data-token-pool]")]
    const fresh = cards.filter((card) => card.dataset.freshness === "fresh")
    const scores = fresh.map((card) => Number(card.dataset.healthScore)).filter((score) => Number.isFinite(score))
    const eligible = scores.length
    const total = cards.length
    const anyStale = cards.some((card) => card.dataset.freshness === "stale")
    let coverage = "none"
    let freshness = "unavailable"
    if (total > 0 && eligible === total) {
      coverage = "complete"
      freshness = "fresh"
    } else if (eligible > 0) {
      coverage = "partial"
      freshness = "partial"
    } else if (anyStale) {
      freshness = "stale"
    }

    const average = eligible === 0 ? null : Math.round(scores.reduce((sum, score) => sum + score, 0) / scores.length)
    const min = eligible === 0 ? null : Math.min(...scores)
    const max = eligible === 0 ? null : Math.max(...scores)
    let status = "NO DATA"
    if (average != null && average >= 80) status = "SAFE"
    else if (average != null && average >= 50) status = "WARNING"
    else if (average != null) status = "DANGER"
    else if (freshness === "stale") status = "STALE"

    const demoOnly = fresh.length > 0 && fresh.every((card) => card.dataset.demo === "true")
    const recommendation = demoOnly ? "No current recommendation" : ({
      SAFE: "TRADE WITH CAUTION",
      WARNING: "MONITOR CLOSELY",
      DANGER: "DO NOT TRADE"
    }[status] || "No current recommendation")

    const networks = [...new Set(fresh.map((card) => card.dataset.network).filter(Boolean))].sort()
    let coverageText = `${eligible} of ${total} pools are current.`
    if (coverage === "partial") coverageText += " Partial coverage. Excluded pools are not in the average."
    if (coverage === "none") coverageText += " No current assessment."
    if (networks.length) coverageText += ` Current networks: ${networks.join(", ")}`

    const flags = []
    const seen = new Set()
    fresh.forEach((card) => {
      let parsed = []
      try {
        parsed = JSON.parse(card.dataset.flags || "[]")
      } catch {
        parsed = []
      }
      parsed.forEach((flag) => {
        if (!seen.has(flag)) {
          seen.add(flag)
          flags.push(flag)
        }
      })
    })

    summary.dataset.freshness = freshness
    summary.dataset.coverage = coverage
    summary.dataset.tone = { SAFE: "safe", WARNING: "warning", DANGER: "danger", STALE: "stale" }[status] || "none"
    this.setField(summary, "status", status)
    this.setField(summary, "coverage", coverageText)
    this.setField(summary, "recommendation", recommendation)
    this.setField(summary, "score", average == null ? "—" : String(average))
    this.setField(summary, "range", `Range: ${min == null ? "—" : min}–${max == null ? "—" : max}`)
    const flagNode = summary.querySelector("[data-field='flags']")
    if (flagNode) {
      flagNode.replaceChildren(...flags.map((flag) => {
        const chip = document.createElement("span")
        chip.className = "flag"
        chip.textContent = flag
        return chip
      }))
      flagNode.classList.toggle("hidden", flags.length === 0)
    }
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

    const destId = incoming.dataset.insertInto
    if (!destId) {
      event.preventDefault()
      return
    }
    if (destId === "analyze-pools") {
      const wanted = (document.getElementById("analyze")?.dataset.symbol || "").toUpperCase()
      const symbols = (incoming.dataset.symbols || "").toUpperCase().split(",").map((item) => item.trim()).filter(Boolean)
      if (!wanted || !symbols.includes(wanted)) {
        event.preventDefault()
        return
      }
    }
    const container = document.getElementById(destId)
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
