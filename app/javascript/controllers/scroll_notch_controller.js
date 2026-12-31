import { Controller } from "@hotwired/stimulus"

// How far you have to keep scrolling to push through the notch
const RESISTANCE = 300
// A pause this long means the next scroll is a new one, which goes straight past
const PAUSE_MS = 150

// Scrolling down the page catches when this element reaches the top of the window.
// Stop there and it stays put; scroll again, or keep pushing, and you go past.
//
// Browsers only let a scroll be held if its first wheel event was cancelled, so
// above the notch the page is moved from here rather than by the browser. Touch
// scrolling sends no wheel events and is left alone.
export default class extends Controller {
  connect() {
    this.onWheel = this.onWheel.bind(this)
    window.addEventListener("wheel", this.onWheel, { passive: false })
  }

  disconnect() {
    window.removeEventListener("wheel", this.onWheel)
  }

  onWheel(event) {
    const paused = event.timeStamp - this.lastWheel > PAUSE_MS
    this.lastWheel = event.timeStamp

    // ctrlKey is a pinch to zoom
    if (event.deltaY <= 0 || event.ctrlKey || !event.cancelable || document.fullscreenElement) {
      this.holding = false
      return
    }

    if (this.holding && !paused) {
      this.pushed += event.deltaY
      if (this.pushed > RESISTANCE) {
        this.holding = false
      } else {
        event.preventDefault()
      }
      return
    }
    this.holding = false

    const distance = this.element.getBoundingClientRect().top
    if (distance < 1 || this.scrollsItself(event.target)) return
    // Beside its details, the player can fit in the window with nothing to scroll to
    if (document.documentElement.scrollHeight - window.innerHeight - window.scrollY < distance) return

    event.preventDefault()
    if (event.deltaY < distance) {
      window.scrollBy({ top: event.deltaY, behavior: "instant" })
    } else {
      this.holding = true
      this.pushed = event.deltaY - distance
      window.scrollBy({ top: distance, behavior: "smooth" })
      this.dispatch("caught")
    }
  }

  // Such as a long list of markers, which should scroll rather than the page
  scrollsItself(element) {
    for (; element && element !== document.body; element = element.parentElement) {
      if (element.scrollHeight > element.clientHeight &&
          /auto|scroll/.test(getComputedStyle(element).overflowY)) return true
    }
    return false
  }
}
