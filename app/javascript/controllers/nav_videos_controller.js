import { Controller } from "@hotwired/stimulus"

// Remembers the filters last used on the Videos page, so the link in the header
// goes back to them. The library isn't one of them: following a library's link
// would otherwise leave Videos showing only that library.
export default class extends Controller {
  static targets = ["link"]

  connect() {
    this.save()
    this.restore()
    this.onFrameLoad = this.onFrameLoad.bind(this)
    document.addEventListener("turbo:frame-load", this.onFrameLoad)
  }

  disconnect() {
    document.removeEventListener("turbo:frame-load", this.onFrameLoad)
  }

  onFrameLoad(event) {
    if (event.target.id === "videos") {
      this.remember(event.target.src)
      this.restore()
    }
  }

  save() {
    if (window.location.pathname === "/videos") {
      this.remember(window.location.href)
    }
  }

  remember(address) {
    const url = new URL(address)
    if (url.pathname !== "/videos") return // Movies, TV and Music Videos use the same frame
    if (url.searchParams.get("library_id")) {
      url.searchParams.delete("library_id")
      url.searchParams.delete("page") // It counted that library's pages
    }
    sessionStorage.setItem("canister-videos-url", url.href)
  }

  restore() {
    const saved = sessionStorage.getItem("canister-videos-url")
    if (saved && this.hasLinkTarget) {
      this.linkTarget.href = saved
    }
  }
}
