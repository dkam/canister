import { Controller } from "@hotwired/stimulus"

// Selects cards in the mixed grid. The first is picked with its checkbox. After
// that, a click anywhere on a card selects it rather than opening it, and a
// shift-click selects everything in between.
export default class extends Controller {
  static targets = ["checkbox", "bar", "count", "tag", "status"]

  // Also runs when a filter or another page replaces the grid
  checkboxTargetConnected() { this.refresh() }
  checkboxTargetDisconnected() { this.refresh() }

  toggle(event) {
    const box = event.currentTarget.querySelector("input[type=checkbox]")

    if (event.target !== box) {
      // Cmd or ctrl-click still opens a new tab
      if (!this.selected.length || event.metaKey || event.ctrlKey) return
      event.preventDefault()
      box.checked = !box.checked
    }

    const boxes = this.checkboxTargets
    const from = boxes.indexOf(this.last)
    if (event.shiftKey && from !== -1) {
      const to = boxes.indexOf(box)
      boxes.slice(Math.min(from, to), Math.max(from, to) + 1).forEach(b => { b.checked = box.checked })
    }

    this.last = box
    this.changed()
  }

  selectAll() {
    this.checkboxTargets.forEach(box => { box.checked = true })
    this.changed()
  }

  clear() {
    this.selected.forEach(box => { box.checked = false })
    this.last = null
    this.changed()
  }

  // The selection stays, so another tag can follow
  submitted(event) {
    if (event.detail.success) this.tagTarget.value = ""
  }

  changed() {
    this.statusTarget.textContent = ""
    this.refresh()
  }

  refresh() {
    const count = this.selected.length
    this.element.toggleAttribute("data-selecting", count > 0)
    if (!this.hasBarTarget) return

    this.barTarget.hidden = count === 0
    this.countTarget.textContent = `${count} selected`
  }

  get selected() {
    return this.checkboxTargets.filter(box => box.checked)
  }
}
