import { Controller } from "@hotwired/stimulus"

const FRAME_WIDTH = 1280

// Pauses the video, finds the faces in the frame on screen, and lets you name them.
// The server draws the boxes and forms; this places them over the picture.
export default class extends Controller {
  static targets = ["layer", "picture", "form", "button", "message"]
  static values = { url: String }

  connect() {
    this._boundClose = () => this.close()
    this._boundPlace = () => this._place()
    this._boundKeydown = (e) => { if (e.key === "Escape" && this._active) this.close() }
    document.addEventListener("keydown", this._boundKeydown)
    window.addEventListener("resize", this._boundPlace)
  }

  disconnect() {
    document.removeEventListener("keydown", this._boundKeydown)
    window.removeEventListener("resize", this._boundPlace)
    this.close()
  }

  toggle() {
    this._active ? this.close() : this._look()
  }

  close() {
    this._active = false
    this._request?.abort()
    this._request = null
    this._watch(null)
    if (this.hasLayerTarget) {
      this.layerTarget.hidden = true
      this.layerTarget.replaceChildren()
    }
    this._say(null)
    this._label("Who’s this?")
  }

  open(event) {
    const button = event.currentTarget
    const form = button.nextElementSibling
    const opening = form.hidden
    this.formTargets.forEach((other) => {
      other.hidden = true
      other.previousElementSibling.setAttribute("aria-expanded", "false")
    })
    if (!opening) return

    form.hidden = false
    button.setAttribute("aria-expanded", "true")
    this._placeForm(form, button)
    form.querySelector("input[name=name]")?.focus({ preventScroll: true })
  }

  async _look() {
    const video = this.element.querySelector("video")
    if (!video) return

    video.pause()
    this._active = true
    this._label("Close")
    this._say("Looking for faces…")
    // Pausing fires its events late, so only a later play or seek should close this
    this._watch(video)

    const request = this._request = new AbortController()
    try {
      const form = new FormData()
      form.set("at", this._time(video))
      const frame = await this._frame(video)
      if (frame) form.set("frame", frame, "frame.jpg")
      if (request.signal.aborted) return

      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "Accept": "text/html",
          "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
        },
        body: form,
        signal: request.signal,
      })
      const body = await response.text()
      if (request.signal.aborted) return
      if (!response.ok) {
        // Only our own short messages are plain text
        const plain = response.headers.get("Content-Type")?.startsWith("text/plain")
        return this._say(plain ? body : "Something went wrong. Try again.")
      }

      this.layerTarget.innerHTML = body
      this.layerTarget.hidden = false
      this._place()
      this._say("Click a face to name it")
    } catch (error) {
      if (error.name !== "AbortError") this._say("Couldn’t reach Canister. Try again.")
    }
  }

  // The picture on screen as a JPEG, which saves the server from fetching it again.
  // Null if the browser won't hand it over, as when it plays straight from S3.
  async _frame(video) {
    if (!video.videoWidth || video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA) return null

    const canvas = document.createElement("canvas")
    canvas.width = Math.min(FRAME_WIDTH, video.videoWidth)
    canvas.height = Math.round(canvas.width * video.videoHeight / video.videoWidth)
    try {
      const context = canvas.getContext("2d")
      context.drawImage(video, 0, 0, canvas.width, canvas.height)
      if (this._isBlank(context, canvas)) return null
      return await new Promise((resolve) => canvas.toBlob(resolve, "image/jpeg", 0.92))
    } catch (error) {
      if (error.name === "SecurityError") return null
      throw error
    }
  }

  // Some browsers draw nothing for some streams, rather than refusing
  _isBlank(context, canvas) {
    const { data } = context.getImageData(0, 0, canvas.width, canvas.height)
    for (let i = 0; i < data.length; i += 4 * 97) {
      if (data[i] > 24 || data[i + 1] > 24 || data[i + 2] > 24) return false
    }
    return true
  }

  // The remuxed MP4 stream restarts its clock at zero from wherever it was asked
  // to start, so add that back on
  _time(video) {
    const start = video.currentSrc.startsWith("http") ? new URL(video.currentSrc).searchParams.get("start") : null
    return video.currentTime + (parseFloat(start) || 0)
  }

  _watch(video) {
    for (const event of ["play", "seeking"]) {
      this._watched?.removeEventListener(event, this._boundClose)
      video?.addEventListener(event, this._boundClose)
    }
    this._watched = video
  }

  // Cover just the picture, not the black bars around it
  _place() {
    const video = this._watched
    if (!video || !this.hasPictureTarget) return

    const host = this.layerTarget.getBoundingClientRect()
    const box = video.getBoundingClientRect()
    const scale = Math.min(box.width / video.videoWidth, box.height / video.videoHeight) || 0
    const width = video.videoWidth * scale
    const height = video.videoHeight * scale
    Object.assign(this.pictureTarget.style, {
      left: `${box.left - host.left + (box.width - width) / 2}px`,
      top: `${box.top - host.top + (box.height - height) / 2}px`,
      width: `${width}px`,
      height: `${height}px`,
    })
  }

  // Beside the face, on whichever side has room, and never outside the player
  _placeForm(form, button) {
    const host = this.layerTarget.getBoundingClientRect()
    const face = button.getBoundingClientRect()
    const gap = 8
    const fitsRight = face.right + gap + form.offsetWidth <= host.right
    const left = fitsRight ? face.right + gap : face.left - gap - form.offsetWidth
    const clamp = (value, min, max) => Math.max(min, Math.min(value, max))
    form.style.left = `${clamp(left, host.left + gap, host.right - form.offsetWidth - gap) - face.left}px`
    form.style.top = `${clamp(face.top, host.top + gap, Math.max(host.top + gap, host.bottom - form.offsetHeight - gap)) - face.top}px`
  }

  _say(text) {
    if (!this.hasMessageTarget) return
    this.messageTarget.textContent = text || ""
    this.messageTarget.hidden = !text
  }

  _label(text) {
    if (this.hasButtonTarget) this.buttonTarget.textContent = text
  }
}
