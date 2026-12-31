import { Controller } from "@hotwired/stimulus"

// An app can open this page with its code in the address, as it would on a Jellyfin
// server: #/quickconnect?code=123456. Connecting is still left to whoever is looking,
// because anyone could have made the link.
export default class extends Controller {
  static targets = ["code"]

  connect() {
    const code = new URLSearchParams(location.hash.split("?")[1]).get("code")
    if (code) this.codeTarget.value = code.replace(/\D/g, "")
  }
}
