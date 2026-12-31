import { Controller } from "@hotwired/stimulus"

// A film's page opens on its poster and backdrop, with the player hidden behind them. As
// soon as the film plays, however that came about, they swap places.
//
// Which one shows is an attribute on <html>, because the page refreshes in place when a
// picture arrives, and that would undo a change to the elements themselves.
export default class extends Controller {
  static targets = ["player"]
  static values = { open: Boolean } // for a link to a moment in the film

  connect() {
    this.onPlay = () => this.show()
    // "play" doesn't bubble, so catch it on the way down to the video
    this.playerTarget.addEventListener("play", this.onPlay, true)
    if (this.openValue) this.show()
  }

  disconnect() {
    this.playerTarget.removeEventListener("play", this.onPlay, true)
    document.documentElement.removeAttribute("data-film-playing")
  }

  play() {
    this.start({ restart: false })
  }

  restart() {
    this.start({ restart: true })
  }

  start(detail) {
    // Even if it can't be played, because the player says why
    this.show()
    document.dispatchEvent(new CustomEvent("canister:play", { detail }))
  }

  show() {
    if (document.documentElement.hasAttribute("data-film-playing")) return

    document.documentElement.setAttribute("data-film-playing", "")
    window.scrollTo({ top: 0 })
    // The button that was pressed has gone
    this.playerTarget.querySelector(".video-js")?.focus({ preventScroll: true })
  }
}
