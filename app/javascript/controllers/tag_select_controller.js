import { Controller } from "@hotwired/stimulus"
import { remoteSelect } from "remote_select"

// TomSelect-based multi-select for tags.
// Values: param (video|image), url (PATCH endpoint), searchUrl (GET /tags/search.json)
export default class extends Controller {
  static values = { url: String, searchUrl: String, createUrl: String, param: { type: String, default: "video" } }

  connect() {
    const csrfToken = document.querySelector("meta[name='csrf-token']")?.content

    this.ts = remoteSelect(this.element.querySelector("select"), {
      searchUrl: this.searchUrlValue,
      createUrl: this.createUrlValue,
      onChange: () => {
        const ids = this.ts.getValue()
        fetch(this.urlValue, {
          method: "PATCH",
          headers: {
            "Content-Type": "application/json",
            "X-CSRF-Token": csrfToken,
            "Accept": "application/json"
          },
          body: JSON.stringify({ [this.paramValue]: { tag_ids: ids } })
        })
      }
    })
  }

  disconnect() {
    if (this.ts) {
      this.ts.destroy()
      this.ts = null
    }
  }
}
