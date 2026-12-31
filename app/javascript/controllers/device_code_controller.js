import { Controller } from "@hotwired/stimulus"

// An app can open this page with its code in the address, as it would on a Jellyfin
// server: #/quickconnect?code=123456. Connecting is still left to whoever is looking,
// because anyone could have made the link.
//
// Signing in on the way here loses what's after the #, so the sign-in page keeps it
// for this tab (sessions/new).
export default class extends Controller {
  static targets = ["code"]

  connect() {
    const code = this.codeIn(location.hash) || this.codeIn(sessionStorage.getItem("device-link"))
    sessionStorage.removeItem("device-link")
    if (code) this.codeTarget.value = code
  }

  codeIn(link) {
    return new URLSearchParams(link?.split("?")[1]).get("code")?.replace(/\D/g, "")
  }
}
