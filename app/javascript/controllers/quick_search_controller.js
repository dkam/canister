import { Controller } from "@hotwired/stimulus"
import { keepOnRefresh } from "keep_on_refresh"

const PAUSE = 120

// The search box in the header. The keyboard stays in the field, and the arrows move
// through what it found. Enter without a choice sends the form, which leads to All.
export default class extends Controller {
  static targets = ["dialog", "input", "results"]
  static values = { url: String }

  connect() {
    this._stopKeeping = keepOnRefresh(this.dialogTarget, () => this.dialogTarget.open)
  }

  disconnect() {
    this._cancel()
    this._stopKeeping()
  }

  // "/", unless somebody is typing, or Cmd or Ctrl and K anywhere
  shortcut(event) {
    if (event.defaultPrevented || event.altKey || document.fullscreenElement) return
    const command = event.metaKey || event.ctrlKey
    if (command ? event.key.toLowerCase() !== "k" : event.key !== "/") return
    if (!command && (event.target.isContentEditable || event.target.matches?.("input, textarea, select"))) return

    event.preventDefault()
    this.open()
  }

  open() {
    if (!this.dialogTarget.open) this.dialogTarget.showModal()
    this.inputTarget.focus()
    this.inputTarget.select()
    this._choose(null)
  }

  close() {
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  // The dialog itself is only clicked where its contents aren't
  closeOutside(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  // A click that opens a new tab leaves the box as it is
  follow(event) {
    if (event.target.closest("a") && !event.metaKey && !event.ctrlKey && !event.shiftKey) this.close()
  }

  submit(event) {
    if (this.inputTarget.value.trim()) this.close()
    else event.preventDefault()
  }

  key(event) {
    event.stopPropagation() // The player has shortcuts of its own
    if (event.isComposing) return

    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      this._move(event.key === "ArrowDown" ? 1 : -1)
    } else if (event.key === "Enter" && event.target === this.inputTarget && this._chosen) {
      event.preventDefault()
      this._chosen.click()
    } else if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
      event.preventDefault()
      this.close()
    }
  }

  type() {
    this._cancel()
    this._choose(null) // What was chosen was for other words
    if (this.inputTarget.value.trim()) this._timer = setTimeout(() => this._search(), PAUSE)
    else this._show("")
  }

  async _search() {
    const request = this._request = new AbortController()
    try {
      const response = await fetch(`${this.urlValue}?q=${encodeURIComponent(this.inputTarget.value)}`, { signal: request.signal })
      if (response.redirected) return window.location.reload() // Signed out
      if (!response.ok) throw new Error(response.statusText)
      const html = await response.text()
      if (!request.signal.aborted) this._show(html)
    } catch (error) {
      if (request.signal.aborted) return
      this._show("")
      const message = document.createElement("p")
      message.className = "px-4 py-8 text-center text-sm text-gray-500 dark:text-gray-400"
      message.textContent = "Couldn’t search. Try again."
      this.resultsTarget.append(message)
    }
  }

  _cancel() {
    clearTimeout(this._timer)
    this._request?.abort()
  }

  _show(html) {
    this.resultsTarget.innerHTML = html
    this.resultsTarget.scrollTop = 0
    this._choose(null)
    this.inputTarget.setAttribute("aria-expanded", this._options.length > 0)
  }

  // Past either end is the field, with nothing chosen
  _move(by) {
    const options = this._options
    const places = options.length + 1
    const place = (options.indexOf(this._chosen) + 1 + by + places) % places
    this._choose(options[place - 1] || null)
  }

  _choose(option) {
    this._options.forEach((other) => other.setAttribute("aria-selected", other === option))
    if (option) {
      this.inputTarget.setAttribute("aria-activedescendant", option.id)
      option.scrollIntoView({ block: "nearest" })
    } else {
      this.inputTarget.removeAttribute("aria-activedescendant")
    }
  }

  get _options() {
    return [...this.resultsTarget.querySelectorAll("[role=option]")]
  }

  get _chosen() {
    return this.resultsTarget.querySelector("[aria-selected=true]")
  }
}
