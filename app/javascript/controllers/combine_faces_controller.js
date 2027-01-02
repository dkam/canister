import { Controller } from "@hotwired/stimulus"
import { keepOnRefresh } from "keep_on_refresh"

// Offers to combine the unnamed people who are ticked
export default class extends Controller {
  static targets = ["tick", "bar", "status", "button"]

  connect() {
    this._stopKeeping = keepOnRefresh(this.element, () => this.ticked > 0)
  }

  disconnect() { this._stopKeeping() }

  // Questions come and go while a check runs
  tickTargetConnected() { this.refresh() }
  tickTargetDisconnected() { this.refresh() }

  clear() {
    this.tickTargets.forEach(tick => { tick.checked = false })
    this.refresh()
  }

  refresh() {
    if (!this.hasBarTarget) return

    const count = this.ticked
    this.barTarget.hidden = count === 0
    this.buttonTarget.disabled = count < 2
    this.statusTarget.textContent = count < 2 ? "Tick who else is this person." : `${count} ticked`
  }

  get ticked() { return this.tickTargets.filter(tick => tick.checked).length }
}
