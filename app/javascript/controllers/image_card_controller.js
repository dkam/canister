import { Controller } from "@hotwired/stimulus"

// Plays an animated image on hover by swapping its still thumbnail for the
// original file.
export default class extends Controller {
  static values = { fileUrl: String }
  static targets = ["picture"]

  connect() {
    this.still = this.pictureTarget.src
    this.play = this.play.bind(this)
    this.stop = this.stop.bind(this)
    this.element.addEventListener("mouseenter", this.play)
    this.element.addEventListener("mouseleave", this.stop)
  }

  disconnect() {
    this.element.removeEventListener("mouseenter", this.play)
    this.element.removeEventListener("mouseleave", this.stop)
    this.stop()
  }

  // The delay avoids loading every file the pointer passes over
  play() {
    this.timer = setTimeout(() => { this.pictureTarget.src = this.fileUrlValue }, 200)
  }

  stop() {
    clearTimeout(this.timer)
    if (this.pictureTarget.src !== this.still) this.pictureTarget.src = this.still
  }
}
