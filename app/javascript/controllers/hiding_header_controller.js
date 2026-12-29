import { Controller } from "@hotwired/stimulus"

// On a page with the full-width player, the header scrolls away with the page so
// the video can fill the window, and comes back as soon as you scroll up, wherever
// you are on the page. It moves exactly as far as the page does.
//
// The offset is a CSS variable on <html> because a Turbo morph refresh would strip
// an inline style from the header itself.
export default class extends Controller {
  connect() {
    this.show()
    this.onScroll = this.onScroll.bind(this)
    window.addEventListener("scroll", this.onScroll, { passive: true })
  }

  disconnect() {
    window.removeEventListener("scroll", this.onScroll)
    this.show()
  }

  onScroll() {
    const y = this.scrollPosition()
    const moved = y - this.lastY
    this.lastY = y

    if (document.getElementById("video-player")) {
      this.moveTo(this.offset + moved)
    } else {
      this.moveTo(0)
    }
  }

  // Also called when something in the header takes keyboard focus
  show() {
    this.lastY = this.scrollPosition()
    this.moveTo(0)
  }

  // Called when the video catches at the top of the window, so that none of it is covered
  hide() {
    this.moveTo(this.element.offsetHeight)
  }

  moveTo(offset) {
    this.offset = Math.max(0, Math.min(this.element.offsetHeight, offset))
    document.documentElement.style.setProperty("--header-offset", `${-this.offset}px`)
  }

  // Safari scrolls past both ends of the page and bounces back, which isn't the
  // reader changing direction
  scrollPosition() {
    const end = document.documentElement.scrollHeight - window.innerHeight
    return Math.max(0, Math.min(end, window.scrollY))
  }
}
