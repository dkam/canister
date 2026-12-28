import { Controller } from "@hotwired/stimulus"

// Offers the names of existing people while typing one
export default class extends Controller {
  static targets = ["input", "list"]
  static values = { url: String }

  disconnect() {
    clearTimeout(this._timer)
  }

  search() {
    clearTimeout(this._timer)
    this._timer = setTimeout(() => this._load(), 150)
  }

  async _load() {
    const query = this.inputTarget.value.trim()
    if (!query) return this.listTarget.replaceChildren()

    const response = await fetch(`${this.urlValue}?q=${encodeURIComponent(query)}`, { headers: { Accept: "application/json" } })
    if (!response.ok || query !== this.inputTarget.value.trim()) return

    const people = await response.json()
    this.listTarget.replaceChildren(...people.filter(p => p.name).map(p => new Option(p.name, p.name)))
  }
}
