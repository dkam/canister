import { Controller } from "@hotwired/stimulus"
import { peopleSelect } from "people_select"

// Picks a group's members for a form. A new person is only made once the form is saved.
export default class extends Controller {
  static values = { searchUrl: String }

  connect() {
    this.select = peopleSelect(this.element, {
      searchUrl: this.searchUrlValue,
      createItem: name => ({ id: `new:${name}`, name }),
    })
  }

  disconnect() {
    this.select?.destroy()
    this.select = null
  }
}
