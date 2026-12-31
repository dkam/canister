import { Controller } from "@hotwired/stimulus"
import { videoTime } from "video_time"

const MESSAGE_TIME = 5000

// Makes the frame on screen the picture of the video, or of the marker that's playing.
// The server takes it from the file, and the page refreshes when it's there.
export default class extends Controller {
  static targets = ["button", "message"]
  static values = { url: String }

  disconnect() {
    clearTimeout(this._timeout)
  }

  async use() {
    const video = this.element.querySelector("video")
    if (!video) return

    this.buttonTarget.disabled = true
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content },
        body: new URLSearchParams({ at: videoTime(video) }),
      })
      this._say(response.ok ? "Picked. The picture will change shortly." : "Something went wrong. Try again.")
    } catch {
      this._say("Couldn’t reach Canister. Try again.")
    } finally {
      this.buttonTarget.disabled = false
    }
  }

  _say(text) {
    clearTimeout(this._timeout)
    this.messageTarget.textContent = text
    this.messageTarget.hidden = false
    this._timeout = setTimeout(() => { this.messageTarget.hidden = true }, MESSAGE_TIME)
  }
}
