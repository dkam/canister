import { Controller } from "@hotwired/stimulus"

// Copies the text of a field
export default class extends Controller {
  static targets = ["field", "button"]

  async copy() {
    this.fieldTarget.select()
    // Browsers only offer the clipboard over HTTPS. Without it, the text is left selected.
    if (!navigator.clipboard) return

    await navigator.clipboard.writeText(this.fieldTarget.value)
    this.buttonTarget.textContent = "Copied"
    clearTimeout(this._timer)
    this._timer = setTimeout(() => { this.buttonTarget.textContent = "Copy link" }, 2000)
  }

  disconnect() {
    clearTimeout(this._timer)
  }
}
