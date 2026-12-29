import { Controller } from "@hotwired/stimulus"

// A link to a marker, which starts playing when it opens.
// Plays a marker's clip while it's on screen, or under the pointer for anyone who
// has asked their system for less motion
export default class extends Controller {
  static targets = ["clip"]

  clipTargetConnected(clip) {
    const play = () => clip.play().catch(() => {})
    const pause = () => clip.pause()

    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      clip.preload = "metadata" // enough to show the first frame
      this.element.addEventListener("pointerenter", play)
      this.element.addEventListener("pointerleave", pause)
      return
    }

    this._observer = new IntersectionObserver((entries) => {
      entries.at(-1).isIntersecting ? play() : pause()
    }, { threshold: 0.25 })
    this._observer.observe(clip)
  }

  clipTargetDisconnected() {
    this._observer?.disconnect()
  }

  open(event) {
    // A new tab would leave the note for the wrong page
    if (event.metaKey || event.ctrlKey || event.shiftKey) return
    sessionStorage.setItem("canister-autoplay", "1")
  }
}
