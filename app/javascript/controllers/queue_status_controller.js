import { Controller } from "@hotwired/stimulus"

// Polls /jobs/status and updates the nav queue badge. Hidden when the queue is
// idle so the nav stays quiet during normal browsing.
export default class extends Controller {
  static targets = ["count", "jobs", "running", "failed"]
  static values = { url: String, interval: { type: Number, default: 5000 } }

  connect() {
    this.refresh()
    this.timer = setInterval(() => this.refresh(), this.intervalValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  async refresh() {
    try {
      const res = await fetch(this.urlValue, { headers: { Accept: "application/json" } })
      if (!res.ok) return
      const { pending, running, failed } = await res.json()
      this._render(pending, running, failed)
    } catch {}
  }

  _render(pending, running, failed) {
    const active = pending + running
    if (active === 0 && failed === 0) {
      this.element.hidden = true
      return
    }
    this.element.hidden = false

    if (this.hasCountTarget) {
      this.jobsTarget.textContent = `${active} ${active === 1 ? "job" : "jobs"}`
      this.runningTarget.textContent = running > 0 ? ` · ${running} running` : ""
      this.countTarget.hidden = active === 0
    }
    if (this.hasFailedTarget) {
      this.failedTarget.textContent = failed > 0 ? `${failed} failed` : ""
      this.failedTarget.hidden = failed === 0
    }
  }
}
