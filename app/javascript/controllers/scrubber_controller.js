import { Controller } from "@hotwired/stimulus"
import { parseSpriteVtt } from "sprite_vtt"
import { keepOnRefresh } from "keep_on_refresh"

const STRIP_HEIGHT = 90

// A draggable filmstrip below the player. Built from the same sprite VTT the
// hover-thumbnails use. Drag or click a frame to seek; the strip tracks the
// player as it plays.
export default class extends Controller {
  static targets = ["content", "slider"]
  static values = { spriteVtt: String, duration: Number }

  connect() {
    this.player = null
    this.scrubWidth = 0
    this.viewportWidth = 0
    this.position = 0
    this.dragging = false
    this._down = false
    this.velocity = 0

    this._boundDown = this._onMouseDown.bind(this)
    this._boundMove = this._onMouseMove.bind(this)
    this._boundUp = this._onMouseUp.bind(this)
    this._boundReady = (e) => this._attachPlayer(e.detail.player)

    this.contentTarget.addEventListener("mousedown", this._boundDown)
    this.contentTarget.addEventListener("mousemove", this._boundMove)
    window.addEventListener("mouseup", this._boundUp)
    // Not the window's size, because a film's page hides the strip until it plays, and the
    // details can move beside it
    this._resizes = new ResizeObserver(() => this._measure())
    this._resizes.observe(this.contentTarget)
    this._stopKeeping = keepOnRefresh(this.element)
    document.addEventListener("canister:player-ready", this._boundReady)

    this._load()
    this._resolvePlayer()
    this.dispatch("connected", { detail: { src: this.spriteVttValue } })
  }

  disconnect() {
    this.contentTarget.removeEventListener("mousedown", this._boundDown)
    this.contentTarget.removeEventListener("mousemove", this._boundMove)
    window.removeEventListener("mouseup", this._boundUp)
    this._resizes.disconnect()
    this._stopKeeping()
    document.removeEventListener("canister:player-ready", this._boundReady)
    if (this.player && this._boundTimeUpdate) {
      this.player.off("timeupdate", this._boundTimeUpdate)
    }
  }

  // --- Sprite strip construction ---

  async _load() {
    if (!this.spriteVttValue) return
    try {
      const res = await fetch(this.spriteVttValue)
      const text = await res.text()
      this._build(parseSpriteVtt(text, this.spriteVttValue))
    } catch (e) {
      console.warn("scrubber: failed to load sprites", e)
    }
  }

  _build(sprites) {
    if (!sprites.length) return

    const sheetW = Math.max(...sprites.map((s) => s.x + s.w))
    const sheetH = Math.max(...sprites.map((s) => s.y + s.h))
    const scale = STRIP_HEIGHT / sprites[0].h
    const frameW = sprites[0].w * scale
    const sizeX = sheetW * scale
    const sizeY = sheetH * scale

    const frag = document.createDocumentFragment()
    sprites.forEach((s, i) => {
      const item = document.createElement("div")
      item.className = "scrubber-item"
      item.dataset.spriteItemId = i
      item.style.width = `${frameW}px`
      item.style.height = `${STRIP_HEIGHT}px`
      item.style.left = `${frameW * i}px`
      item.style.backgroundImage = `url(${s.url})`
      item.style.backgroundPosition = `${-s.x * scale}px ${-s.y * scale}px`
      item.style.backgroundSize = `${sizeX}px ${sizeY}px`

      const label = document.createElement("span")
      label.className = "scrubber-item-time"
      label.textContent = formatTime(s.start)
      item.appendChild(label)

      frag.appendChild(item)
    })

    this.sliderTarget.appendChild(frag)
    this.scrubWidth = frameW * sprites.length
    this._measure()
  }

  // --- Player wiring ---

  _resolvePlayer() {
    const el = document.querySelector("#video-player-element")
    const player =
      el &&
      (el.player ||
        (window.videojs && window.videojs.getPlayer
          ? window.videojs.getPlayer("video-player-element")
          : null))
    if (player) this._attachPlayer(player)
  }

  _attachPlayer(player) {
    if (!player || this.player === player) return
    this.player = player
    this._boundTimeUpdate = () => {
      if (!this.dragging) this._syncToTime(player.currentTime() || 0)
    }
    player.on("timeupdate", this._boundTimeUpdate)
    player.one("loadedmetadata", () => this._measure())
    this._measure()
  }

  _duration() {
    const d = this.player && this.player.duration ? this.player.duration() : 0
    return d && isFinite(d) && d > 0 ? d : this.durationValue || 1
  }

  // --- Positioning ---

  _measure() {
    this.viewportWidth = this.contentTarget.clientWidth
    if (this.player) this._syncToTime(this.player.currentTime() || 0)
  }

  _syncToTime(time) {
    if (!this.scrubWidth || !this.viewportWidth) return
    const pct = time / this._duration()
    this._setPosition(this.viewportWidth / 2 - pct * this.scrubWidth, false)
  }

  _setPosition(value, seek) {
    if (!this.scrubWidth) return
    const mid = this.viewportWidth / 2

    let newPos, pct
    if (value >= mid) {
      pct = 0
      newPos = mid
    } else if (value <= mid - this.scrubWidth) {
      pct = 1
      newPos = mid - this.scrubWidth
    } else {
      pct = (mid - value) / this.scrubWidth
      newPos = value
    }

    this.sliderTarget.style.transform = `translateX(${newPos}px)`
    this.position = newPos

    if (seek && this.player) {
      this.player.currentTime(pct * this._duration())
    }
  }

  // --- Drag / click ---

  _onMouseDown(e) {
    if (e.button !== 0) return
    e.preventDefault()
    this._down = true
    this.dragging = false
    this._lastX = e.clientX
    this._startX = e.clientX
    this.velocity = 0
  }

  _onMouseMove(e) {
    if (!this._down) return
    const delta = e.clientX - this._lastX
    if (!this.dragging && delta !== 0) {
      this.dragging = true
      this.contentTarget.classList.add("dragging")
    }
    this.velocity = e.movementX
    this._setPosition(this.position + delta, false)
    this._lastX = e.clientX
  }

  _onMouseUp(e) {
    if (!this._down) return
    this._down = false
    this.contentTarget.classList.remove("dragging")

    const mid = this.viewportWidth / 2
    let newPos = this.position
    const moved = Math.abs(e.clientX - this._startX)
    const item = e.target.closest ? e.target.closest(".scrubber-item") : null

    if (moved < 1 && item) {
      const rect = item.getBoundingClientRect()
      newPos = mid - (item.offsetLeft + (e.clientX - rect.left))
    } else if (Math.abs(this.velocity) > 25) {
      newPos = this.position + this.velocity * 10
    }

    this.dragging = false
    this._setPosition(newPos, true)
  }

  // --- Page buttons ---

  pageBack() {
    this._setPosition(this.position + this.viewportWidth, true)
  }

  pageForward() {
    this._setPosition(this.position - this.viewportWidth, true)
  }
}

function formatTime(seconds) {
  const s = Math.floor(seconds % 60)
    .toString()
    .padStart(2, "0")
  const m = Math.floor((seconds / 60) % 60)
  const h = Math.floor(seconds / 3600)
  if (h > 0) return `${h}:${m.toString().padStart(2, "0")}:${s}`
  return `${m}:${s}`
}
