import { Controller } from "@hotwired/stimulus"

// Draws a pool's history as three small charts that share one time axis:
// health score, liquidity, and price. Different units get different charts,
// never a second y-axis. One crosshair runs through all three and one tooltip
// reads every value at that time, plus any alert that fired there.
//
// The data comes from the server as JSON in a script tag. The chart is drawn
// at the container's real width and redrawn when that width changes. All text
// goes in through textContent, never as HTML.

const SVG = "http://www.w3.org/2000/svg"
const PANEL_HEIGHT = 112
const PANEL_GAP = 18
const TITLE_HEIGHT = 22
const LANE_HEIGHT = 22
const AXIS_HEIGHT = 26
const MARGIN = { left: 60, right: 16 }

const PANELS = [
  {
    key: "score",
    label: "Health score",
    format: (v) => String(Math.round(v)),
    domain: () => [0, 100],
    area: true,
    refs: [
      { value: 80, label: "Safe from 80" },
      { value: 50, label: "Danger below 50" },
    ],
  },
  { key: "liquidity", label: "Liquidity", format: (v) => usdCompact(v), domain: (values) => [0, niceMax(Math.max(...values))], area: true },
  { key: "price", label: "Price", format: (v) => price(v), tick: (v) => price(v, 3), domain: (values) => padded(values), area: false },
]

export default class extends Controller {
  static targets = ["data", "plots", "tip"]

  connect() {
    try {
      this.history = JSON.parse(this.dataTarget.textContent)
    } catch {
      return
    }
    this.points = (this.history.points || []).map((p) => ({ ...p, time: Date.parse(p.t) })).filter((p) => !Number.isNaN(p.time))
    this.alerts = (this.history.alerts || []).map((a) => ({ ...a, time: Date.parse(a.observed_at) })).filter((a) => !Number.isNaN(a.time))
    this.index = null
    this.observer = new ResizeObserver(() => this.render())
    this.observer.observe(this.element)
    this.render()
  }

  disconnect() {
    this.observer?.disconnect()
  }

  render() {
    const width = Math.floor(this.element.clientWidth)
    if (!width || this.points.length < 2 || width === this.width) return
    this.width = width

    const panels = PANELS.filter((panel) => this.points.some((p) => Number.isFinite(p[panel.key])))
    const plotWidth = width - MARGIN.left - MARGIN.right
    const t0 = this.points[0].time
    const t1 = this.points[this.points.length - 1].time
    const span = Math.max(1, t1 - t0)
    this.x = (time) => MARGIN.left + ((time - t0) / span) * plotWidth

    const height = LANE_HEIGHT + panels.length * (PANEL_HEIGHT + TITLE_HEIGHT + PANEL_GAP) + AXIS_HEIGHT
    const svg = el("svg", { viewBox: `0 0 ${width} ${height}`, width, height, class: "history__svg", "aria-hidden": "true" })

    this.drawAlertLane(svg, height)

    this.panels = []
    let top = LANE_HEIGHT
    panels.forEach((panel) => {
      this.panels.push(this.drawPanel(svg, panel, top + TITLE_HEIGHT, plotWidth))
      top += PANEL_HEIGHT + TITLE_HEIGHT + PANEL_GAP
    })

    this.drawTimeAxis(svg, top - PANEL_GAP + 18, t0, t1)

    this.crosshair = el("line", { class: "history__crosshair", y1: LANE_HEIGHT, y2: top - PANEL_GAP, visibility: "hidden" })
    svg.appendChild(this.crosshair)
    this.panels.forEach((panel) => svg.appendChild(panel.dot))

    this.plotsTarget.replaceChildren(svg)
    if (this.index != null) this.show(this.index)
  }

  // Alert markers in a lane above the charts: a triangle for critical and a
  // diamond for a warning, the same shapes as the status pills. A faint rule
  // runs down through every chart at the same moment.
  drawAlertLane(svg, height) {
    const lane = el("g", { class: "history__lane" })
    this.alerts.forEach((alert) => {
      const x = this.x(alert.time)
      if (x < MARGIN.left - 1 || x > this.width - MARGIN.right + 1) return
      lane.appendChild(el("line", { class: "history__event-rule", x1: x, x2: x, y1: LANE_HEIGHT - 4, y2: height - AXIS_HEIGHT }))
      const size = 7
      const shape = alert.severity === "critical"
        ? el("polygon", { points: `${x},${LANE_HEIGHT - 4 - size * 1.7} ${x + size},${LANE_HEIGHT - 4} ${x - size},${LANE_HEIGHT - 4}` })
        : el("polygon", { points: `${x},${LANE_HEIGHT - 4 - size * 2} ${x + size},${LANE_HEIGHT - 4 - size} ${x},${LANE_HEIGHT - 4} ${x - size},${LANE_HEIGHT - 4 - size}` })
      shape.setAttribute("class", `history__marker history__marker--${alert.severity}`)
      shape.dataset.testid = "history-marker"
      lane.appendChild(shape)
    })
    svg.appendChild(lane)
  }

  drawPanel(svg, panel, top, plotWidth) {
    const values = this.points.map((p) => p[panel.key]).filter(Number.isFinite)
    const [lo, hi] = panel.domain(values)
    const range = hi - lo || 1
    const y = (v) => top + PANEL_HEIGHT - ((v - lo) / range) * PANEL_HEIGHT
    const g = el("g", { class: "history__panel", "data-panel": panel.key })

    // Title, with the newest value as the one direct label.
    const latest = [...this.points].reverse().find((p) => Number.isFinite(p[panel.key]))
    const title = el("text", { x: MARGIN.left, y: top - 8, class: "history__title" })
    title.appendChild(tspan(panel.label))
    if (latest) title.appendChild(tspan(`  ${panel.format(latest[panel.key])}`, "history__title-value"))
    g.appendChild(title)

    // Three recessive gridlines with clean tick labels.
    ticks(lo, hi, 3).forEach((tick) => {
      const ty = y(tick)
      g.appendChild(el("line", { class: "history__grid", x1: MARGIN.left, x2: MARGIN.left + plotWidth, y1: ty, y2: ty }))
      const label = el("text", { x: MARGIN.left - 8, y: ty + 4, class: "history__tick", "text-anchor": "end" })
      label.textContent = (panel.tick || panel.format)(tick)
      g.appendChild(label)
    })

    // Threshold lines, dashed, named at their end.
    ;(panel.refs || []).forEach((ref) => {
      const ry = y(ref.value)
      g.appendChild(el("line", { class: "history__ref", x1: MARGIN.left, x2: MARGIN.left + plotWidth, y1: ry, y2: ry }))
      const label = el("text", { x: MARGIN.left + plotWidth - 4, y: ry - 5, class: "history__ref-label", "text-anchor": "end" })
      label.textContent = ref.label
      g.appendChild(label)
    })

    // The line breaks where a reading is missing instead of bridging the gap.
    const segments = []
    let current = []
    this.points.forEach((p) => {
      if (Number.isFinite(p[panel.key])) current.push([this.x(p.time), y(p[panel.key])])
      else if (current.length) { segments.push(current); current = [] }
    })
    if (current.length) segments.push(current)

    segments.forEach((segment) => {
      const d = segment.map(([px, py], i) => `${i ? "L" : "M"}${px.toFixed(1)},${py.toFixed(1)}`).join("")
      if (panel.area && segment.length > 1) {
        const base = y(lo)
        const first = segment[0]
        const last = segment[segment.length - 1]
        g.appendChild(el("path", { class: "history__area", d: `${d}L${last[0].toFixed(1)},${base}L${first[0].toFixed(1)},${base}Z` }))
      }
      g.appendChild(el("path", { class: "history__line", d }))
    })

    if (latest) {
      g.appendChild(el("circle", { class: "history__end", cx: this.x(latest.time), cy: y(latest[panel.key]), r: 4 }))
    }

    svg.appendChild(g)
    const dot = el("circle", { class: "history__dot", r: 4.5, visibility: "hidden" })
    return { ...panel, y, dot }
  }

  drawTimeAxis(svg, y, t0, t1) {
    const count = Math.max(2, Math.min(6, Math.floor((this.width - MARGIN.left) / 110)))
    for (let i = 0; i < count; i += 1) {
      const time = t0 + ((t1 - t0) * i) / (count - 1)
      const label = el("text", { x: this.x(time), y, class: "history__tick", "text-anchor": i === 0 ? "start" : i === count - 1 ? "end" : "middle" })
      label.textContent = clock(time, t1 - t0)
      svg.appendChild(label)
    }
  }

  // ── Reading the chart ────────────────────────────────────────────────

  hover(event) {
    if (!this.points.length || !this.x) return
    const box = this.element.getBoundingClientRect()
    const px = event.clientX - box.left
    let best = 0
    let bestDistance = Infinity
    this.points.forEach((p, i) => {
      const distance = Math.abs(this.x(p.time) - px)
      if (distance < bestDistance) { best = i; bestDistance = distance }
    })
    this.show(best)
  }

  focus() {
    this.show(this.index ?? this.points.length - 1)
  }

  step(event) {
    const moves = { ArrowLeft: -1, ArrowRight: 1, Home: -Infinity, End: Infinity }
    if (!(event.key in moves)) return
    event.preventDefault()
    const next = (this.index ?? this.points.length - 1) + moves[event.key]
    this.show(Math.max(0, Math.min(this.points.length - 1, next)))
  }

  leave() {
    this.index = null
    this.crosshair?.setAttribute("visibility", "hidden")
    this.panels?.forEach((panel) => panel.dot.setAttribute("visibility", "hidden"))
    this.tipTarget.hidden = true
  }

  show(index) {
    const point = this.points[index]
    if (!point || !this.panels) return
    this.index = index
    const x = this.x(point.time)
    this.crosshair.setAttribute("x1", x)
    this.crosshair.setAttribute("x2", x)
    this.crosshair.setAttribute("visibility", "visible")

    const rows = [["Time", fullClock(point.time)]]
    this.panels.forEach((panel) => {
      const value = point[panel.key]
      if (Number.isFinite(value)) {
        panel.dot.setAttribute("cx", x)
        panel.dot.setAttribute("cy", panel.y(value))
        panel.dot.setAttribute("visibility", "visible")
        rows.push([panel.label, panel.format(value)])
      } else {
        panel.dot.setAttribute("visibility", "hidden")
        rows.push([panel.label, "—"])
      }
    })
    if (Number.isFinite(point.trades_h1)) rows.push(["Trades, last hour", String(point.trades_h1)])

    // Alerts that fired at this reading.
    const here = this.alerts.filter((alert) => Math.abs(alert.time - point.time) < 1000)

    const tip = this.tipTarget
    const list = document.createElement("dl")
    rows.forEach(([key, value]) => {
      const row = document.createElement("div")
      const dt = document.createElement("dt")
      const dd = document.createElement("dd")
      dt.textContent = key
      dd.textContent = value
      row.append(dt, dd)
      list.appendChild(row)
    })
    const children = [list]
    here.forEach((alert) => {
      const note = document.createElement("p")
      note.className = `history__tip-alert history__tip-alert--${alert.severity}`
      note.textContent = `${alert.title}: ${alert.detail}`
      children.push(note)
    })
    tip.replaceChildren(...children)
    tip.hidden = false

    const tipWidth = tip.offsetWidth
    const left = x + 14 + tipWidth > this.width ? x - 14 - tipWidth : x + 14
    tip.style.left = `${Math.max(0, left)}px`
    tip.style.top = `${LANE_HEIGHT}px`
  }
}

// ── Helpers ──────────────────────────────────────────────────────────────

function el(name, attrs = {}) {
  const node = document.createElementNS(SVG, name)
  Object.entries(attrs).forEach(([key, value]) => node.setAttribute(key, value))
  return node
}

function tspan(text, className) {
  const node = el("tspan", className ? { class: className } : {})
  node.textContent = text
  return node
}

function ticks(lo, hi, count) {
  const step = (hi - lo) / (count - 1)
  return Array.from({ length: count }, (_, i) => lo + step * i)
}

function niceMax(value) {
  if (!Number.isFinite(value) || value <= 0) return 1
  const magnitude = 10 ** Math.floor(Math.log10(value))
  const steps = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]
  return steps.map((s) => s * magnitude).find((s) => s >= value * 1.05) || 10 * magnitude
}

function padded(values) {
  const lo = Math.min(...values)
  const hi = Math.max(...values)
  const pad = (hi - lo) * 0.1 || hi * 0.05 || 1
  return [Math.max(0, lo - pad), hi + pad]
}

function usdCompact(value) {
  const abs = Math.abs(value)
  if (abs >= 1e9) return `$${trim(value / 1e9)}B`
  if (abs >= 1e6) return `$${trim(value / 1e6)}M`
  if (abs >= 1e4) return `$${trim(value / 1e3)}K`
  return `$${Math.round(value).toLocaleString("en-US")}`
}

function trim(value) {
  return value >= 100 ? String(Math.round(value)) : value.toFixed(1).replace(/\.0$/, "")
}

function price(value, digits = 4) {
  if (value === 0) return "$0"
  if (Math.abs(value) < 1) return `$${Number(value.toPrecision(digits))}`
  return `$${value.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
}

function clock(time, span) {
  const date = new Date(time)
  const hm = `${String(date.getUTCHours()).padStart(2, "0")}:${String(date.getUTCMinutes()).padStart(2, "0")}`
  if (span < 10 * 60 * 1000) return `${hm}:${String(date.getUTCSeconds()).padStart(2, "0")}`
  return hm
}

function fullClock(time) {
  return new Date(time).toISOString().replace("T", " ").replace(/\.\d+Z$/, " UTC")
}
