import { Controller } from "@hotwired/stimulus"
import { remoteSelect } from "remote_select"

const SHOWN_FOR = 6000

// Tags the marker that B just made, without stopping the video. It doesn't take the
// keyboard until it's asked to, so the player's shortcuts carry on working.
export default class extends Controller {
  static targets = ["message"]
  static values = { url: String, searchUrl: String, createUrl: String }

  connect() {
    this.select = remoteSelect(this.element.querySelector("select"), {
      searchUrl: this.searchUrlValue,
      createUrl: this.createUrlValue,
      onChange: () => this._save(),
    })
    // Before the select sees the key, or the Enter that picks a tag would close this too
    this._boundFinish = (event) => this._finish(event)
    this.element.addEventListener("keydown", this._boundFinish, { capture: true })
    this.wait()
  }

  disconnect() {
    clearTimeout(this._timer)
    this.element.removeEventListener("keydown", this._boundFinish, { capture: true })
    this.select?.destroy()
    this.select = null
  }

  shortcut(event) {
    if (event.key.toLowerCase() !== "t" || event.ctrlKey || event.metaKey || event.altKey) return
    if (event.target.isContentEditable || event.target.matches?.("input, textarea, select")) return

    event.preventDefault()
    this.select.focus()
  }

  stay() {
    clearTimeout(this._timer)
  }

  wait() {
    clearTimeout(this._timer)
    this._timer = setTimeout(() => this._leaveUnlessUsed(), SHOWN_FOR)
  }

  _leaveUnlessUsed() {
    if (this.element.matches(":focus-within, :hover")) return this.wait()
    this._close()
  }

  // Escape, or Enter with nothing typed
  _finish(event) {
    const done = event.key === "Enter" && !this.select.inputValue() && !this.select.activeOption
    if (event.key !== "Escape" && !done) return

    event.preventDefault()
    event.stopPropagation()
    this._close()
  }

  async _close() {
    clearTimeout(this._timer)
    this.select?.blur()
    await this.element.animate([{ opacity: 1 }, { opacity: 0 }], 200).finished.catch(() => {})
    this.element.remove()
  }

  // One at a time, so that an earlier choice can't arrive last
  _save() {
    const ids = this.select.getValue()
    this._saving = (this._saving || Promise.resolve()).then(() => this._send(ids))
  }

  async _send(ids) {
    const response = await fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
        "Accept": "text/vnd.turbo-stream.html",
      },
      body: JSON.stringify({ video_marker: { tag_ids: ids } }),
    }).catch(() => null)
    if (response?.ok) window.Turbo.renderStreamMessage(await response.text())
    else if (this.hasMessageTarget) this.messageTarget.textContent = "Couldn’t save the tags. Try again."
  }
}
