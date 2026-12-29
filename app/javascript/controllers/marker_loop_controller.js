import { Controller } from "@hotwired/stimulus"

// The button that repeats a marker. The player does the looping, and says which
// marker it's on, because seeking away ends it too.
export default class extends Controller {
  static values = { id: String }

  connect() {
    this.show()
  }

  toggle() {
    document.dispatchEvent(new CustomEvent("canister:loop-marker", { detail: { id: this.idValue } }))
  }

  show() {
    const looping = document.getElementById("video-player")?.dataset.looping
    this.element.setAttribute("aria-pressed", looping === this.idValue)
  }
}
