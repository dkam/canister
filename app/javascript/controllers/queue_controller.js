import { Controller } from "@hotwired/stimulus"

// Remembers the videos in a grid, in order, for the player's previous and next buttons
export default class extends Controller {
  static values = { source: { type: String, default: "videos-index" } }

  connect() {
    this.save = this.save.bind(this)
    // More of them arrive with scrolling, and different ones with a filter
    this.element.addEventListener("endless:loaded", this.save)
    this.element.addEventListener("turbo:frame-load", this.save)
    this.save()
  }

  disconnect() {
    this.element.removeEventListener("endless:loaded", this.save)
    this.element.removeEventListener("turbo:frame-load", this.save)
  }

  save() {
    const ids = [...new Set(
      [...this.element.querySelectorAll("[data-video-id]")]
        .map(el => el.dataset.videoId)
    )]
    console.debug("[queue-controller]", { count: ids.length, ids })
    if (ids.length === 0) return

    sessionStorage.setItem("canister-queue", JSON.stringify({
      ids,
      source: this.sourceValue
    }))
  }
}
