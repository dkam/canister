import { Controller } from "@hotwired/stimulus"

// Debug overlay: draws stored face bounding boxes on the player, coloured and
// labelled per detected person. Boxes are sparse (~1/sec, reps only), so they
// snap between positions rather than tracking motion smoothly.
export default class extends Controller {
  static targets = ["layer", "toggle"]
  static values = {
    faces: Array,
    videoWidth: Number,
    videoHeight: Number,
  }

  connect() {
    this.enabled = false
    this._boundRender = () => this._render()
    this._attachMedia()
    window.addEventListener("resize", this._boundRender)
  }

  disconnect() {
    window.removeEventListener("resize", this._boundRender)
    this._detachMedia()
  }

  toggle() {
    this.enabled = !this.enabled
    if (this.hasToggleTarget) this.toggleTarget.dataset.active = String(this.enabled)
    this._render()
  }

  // --- media wiring -------------------------------------------------------

  _attachMedia() {
    const video = this.element.querySelector("video")
    if (!video) {
      // video.js may not have rendered the element yet; retry shortly.
      this._retry = setTimeout(() => this._attachMedia(), 200)
      return
    }
    this.video = video
    for (const ev of ["timeupdate", "seeked", "loadedmetadata", "playing"]) {
      video.addEventListener(ev, this._boundRender)
    }
  }

  _detachMedia() {
    if (this._retry) clearTimeout(this._retry)
    if (!this.video) return
    for (const ev of ["timeupdate", "seeked", "loadedmetadata", "playing"]) {
      this.video.removeEventListener(ev, this._boundRender)
    }
  }

  // --- rendering ----------------------------------------------------------

  _render() {
    if (!this.hasLayerTarget) return
    if (!this.enabled || !this.video) {
      this.layerTarget.replaceChildren()
      return
    }

    const t = this.video.currentTime || 0
    const rect = this._contentRect()
    const els = []

    for (const tracklet of this.facesValue) {
      if (t < tracklet.start || t > tracklet.end) continue
      const box = this._nearestBox(tracklet.boxes, t)
      if (box) els.push(this._boxEl(box, tracklet.person_id, rect))
    }

    this.layerTarget.replaceChildren(...els)
  }

  _nearestBox(boxes, t) {
    let best = null
    let bestDelta = Infinity
    for (const b of boxes) {
      const d = Math.abs(b.t - t)
      if (d < bestDelta) {
        bestDelta = d
        best = b
      }
    }
    return best
  }

  // The video content is letterboxed inside the player element; compute the
  // displayed content rect (relative to this host) so boxes line up.
  _contentRect() {
    const el = this.video || this.element
    const r = el.getBoundingClientRect()
    const host = this.element.getBoundingClientRect()
    let left = r.left - host.left
    let top = r.top - host.top
    let w = r.width
    let h = r.height

    const vw = this.videoWidthValue
    const vh = this.videoHeightValue
    if (vw && vh && w && h) {
      const boxAspect = w / h
      const contentAspect = vw / vh
      let cw, ch
      if (boxAspect > contentAspect) {
        ch = h
        cw = h * contentAspect
      } else {
        cw = w
        ch = w / contentAspect
      }
      left += (w - cw) / 2
      top += (h - ch) / 2
      w = cw
      h = ch
    }
    return { left, top, w, h }
  }

  _boxEl(box, personId, rect) {
    const color = this._color(personId)
    const div = document.createElement("div")
    div.className = "absolute border-2 rounded-sm"
    div.style.borderColor = color
    div.style.left = `${rect.left + box.x * rect.w}px`
    div.style.top = `${rect.top + box.y * rect.h}px`
    div.style.width = `${box.w * rect.w}px`
    div.style.height = `${box.h * rect.h}px`

    const label = document.createElement("span")
    label.textContent = personId ? `Person ${personId.slice(0, 3)}` : "?"
    label.className = "absolute -top-4 left-0 px-1 text-[10px] font-mono leading-tight whitespace-nowrap rounded"
    label.style.background = color
    label.style.color = "#fff"
    div.appendChild(label)
    return div
  }

  _color(personId) {
    if (!personId) return "hsl(0, 0%, 60%)"
    let h = 0
    for (let i = 0; i < personId.length; i++) {
      h = (h * 31 + personId.charCodeAt(i)) % 360
    }
    return `hsl(${h}, 70%, 55%)`
  }
}
