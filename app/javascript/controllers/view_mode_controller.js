import { Controller } from "@hotwired/stimulus"

const MODES = ["grid", "list", "wall"]

// The buttons and lists are in a frame that filters replace, so each new one is set
// as it arrives.
export default class extends Controller {
  static values = { key: { type: String, default: "view-mode" } }
  static targets = ["gridContainer", "listContainer", "wallContainer", "gridBtn", "listBtn", "wallBtn"]

  gridContainerTargetConnected(element) { this._show(element, "grid") }
  listContainerTargetConnected(element) { this._show(element, "list") }
  wallContainerTargetConnected(element) { this._show(element, "wall") }
  gridBtnTargetConnected(element) { this._mark(element, "grid") }
  listBtnTargetConnected(element) { this._mark(element, "list") }
  wallBtnTargetConnected(element) { this._mark(element, "wall") }

  grid() { this._choose("grid") }
  list() { this._choose("list") }
  wall() { this._choose("wall") }

  get _mode() {
    return localStorage.getItem(`canister-${this.keyValue}`) || "grid"
  }

  _choose(chosen) {
    localStorage.setItem(`canister-${this.keyValue}`, chosen)

    MODES.forEach(mode => {
      this[`${mode}ContainerTargets`].forEach(element => this._show(element, mode))
      this[`${mode}BtnTargets`].forEach(element => this._mark(element, mode))
    })
  }

  _show(container, mode) {
    container.classList.toggle("hidden", mode !== this._mode)
  }

  _mark(button, mode) {
    const chosen = ["bg-white", "dark:bg-gray-600", "text-gray-900", "dark:text-white"]
    chosen.forEach(name => button.classList.toggle(name, mode === this._mode))
  }
}
