import { Controller } from "@hotwired/stimulus"
import { remoteSelect } from "remote_select"

// Picks a video's one studio, or adds a new one.
// Values: url (PATCH video endpoint), searchUrl (GET /studios/search.json), createUrl (POST /studios)
export default class extends Controller {
  static values = { url: String, searchUrl: String, createUrl: String }

  connect() {
    this.ts = remoteSelect(this.element.querySelector("select"), {
      searchUrl: this.searchUrlValue,
      createUrl: this.createUrlValue,
      maxItems: 1,
      onChange: (id) => this._save(id),
    })
  }

  disconnect() {
    this.ts?.destroy()
    this.ts = null
  }

  async _save(id) {
    const response = await fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
        "Accept": "application/json",
      },
      body: JSON.stringify({ video: { studio_id: id || null } }),
    })
    const link = document.getElementById("studio-link")
    if (response.ok && link) link.src = window.location.href
  }
}
