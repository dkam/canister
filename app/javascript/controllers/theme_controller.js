import { Controller } from "@hotwired/stimulus"

const KEY = "canister-theme"

// The Light, Dark and Auto menu in the header. Auto ("system") follows the device, and is what
// a browser starts with. shared/_theme_script does the same before the page is first drawn.
export default class extends Controller {
  static targets = ["icon", "choice", "menu"]

  connect() {
    this.media = window.matchMedia("(prefers-color-scheme: dark)")
    this._onMedia = () => this.render()
    this.media.addEventListener("change", this._onMedia)
    this.render()
  }

  disconnect() {
    this.media.removeEventListener("change", this._onMedia)
  }

  get current() {
    return localStorage.getItem(KEY) || "system"
  }

  choose({ params }) {
    localStorage.setItem(KEY, params.choice)
    this.render()
    this.menuTarget.hidePopover()
  }

  // Also runs after a page refresh, which puts the menu back as the server sent it, and when
  // another tab changes the choice.
  render() {
    const current = this.current
    const dark = current === "dark" || (current === "system" && this.media.matches)
    const root = document.documentElement
    root.classList.toggle("dark", dark)
    root.style.colorScheme = dark ? "dark" : "light"

    this.iconTargets.forEach(icon => icon.classList.toggle("hidden", icon.dataset.theme !== current))
    this.choiceTargets.forEach(choice => choice.setAttribute("aria-pressed", choice.dataset.themeChoiceParam === current))
  }
}
