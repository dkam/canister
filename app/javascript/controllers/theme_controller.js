import { Controller } from "@hotwired/stimulus"

const KEY = "canister-theme"
const ORDER = ["light", "dark", "system"]

export default class extends Controller {
  static targets = ["light", "dark", "system"]

  connect() {
    this.media = window.matchMedia("(prefers-color-scheme: dark)")
    this._onMedia = () => { if (this.current === "system") this._apply() }
    this.media.addEventListener("change", this._onMedia)
    this._render()
  }

  disconnect() {
    this.media.removeEventListener("change", this._onMedia)
  }

  get current() {
    return localStorage.getItem(KEY) || "system"
  }

  toggle() {
    const next = ORDER[(ORDER.indexOf(this.current) + 1) % ORDER.length]
    localStorage.setItem(KEY, next)
    this._render()
  }

  _apply() {
    const dark = this.current === "dark" || (this.current === "system" && this.media.matches)
    const root = document.documentElement
    root.classList.toggle("dark", dark)
    root.style.colorScheme = dark ? "dark" : "light"
  }

  _render() {
    this._apply()
    ORDER.forEach(t => {
      if (this[`has${t[0].toUpperCase()}${t.slice(1)}Target`]) {
        this[`${t}Target`].classList.toggle("hidden", t !== this.current)
      }
    })
  }
}
