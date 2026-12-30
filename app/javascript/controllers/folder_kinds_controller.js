import { Controller } from "@hotwired/stimulus"

// The folders on a library's form that hold a different type of video
export default class extends Controller {
  static targets = ["rows", "row", "template"]

  add() {
    this.rowsTarget.append(this.templateTarget.content.cloneNode(true))
    this.rowTargets.at(-1).querySelector("input").focus()
  }

  remove(event) {
    event.target.closest("[data-folder-kinds-target=row]").remove()
  }
}
