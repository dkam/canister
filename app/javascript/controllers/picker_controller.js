import { Controller } from "@hotwired/stimulus"
import { peopleSelect } from "people_select"
import { remoteSelect } from "remote_select"

// Turns a form's multiple select into a searchable one. It's saved with the form.
export default class extends Controller {
  static values = { searchUrl: String, createUrl: String, people: Boolean }

  connect() {
    const pick = this.peopleValue ? peopleSelect : remoteSelect
    this.select = pick(this.element.querySelector("select"), {
      searchUrl: this.searchUrlValue,
      createUrl: this.createUrlValue,
    })
  }

  disconnect() {
    this.select?.destroy()
    this.select = null
  }
}
