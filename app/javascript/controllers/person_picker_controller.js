import { Controller } from "@hotwired/stimulus"
import { peopleSelect } from "people_select"

// Picks one person for a form, or a new name if it has somewhere to put one. A new
// person is only made once the form is saved.
export default class extends Controller {
  static targets = ["select", "personId", "newName"]
  static values = { searchUrl: String }

  connect() {
    this.select = peopleSelect(this.selectTarget, {
      searchUrl: this.searchUrlValue,
      createItem: this.hasNewNameTarget && (name => ({ id: `new:${name}`, name, isNew: true })),
      maxItems: 1,
      onChange: (id) => this.#chosen(id),
    })
  }

  disconnect() {
    this.select?.destroy()
    this.select = null
  }

  #chosen(id) {
    const person = this.select.options[id]
    this.personIdTarget.value = person && !person.isNew ? person.id : ""
    if (this.hasNewNameTarget) this.newNameTarget.value = person?.isNew ? person.name : ""
  }
}
