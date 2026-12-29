import { Controller } from "@hotwired/stimulus"
import { remoteSelect } from "remote_select"

// Turns a form's multiple select into a searchable one. It's saved with the form.
export default class extends Controller {
  static values = { searchUrl: String, createUrl: String }

  connect() {
    this.select = remoteSelect(this.element.querySelector("select"), {
      searchUrl: this.searchUrlValue,
      createUrl: this.createUrlValue,
    })
  }

  disconnect() {
    this.select?.destroy()
    this.select = null
  }
}
