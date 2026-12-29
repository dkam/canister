import { Controller } from "@hotwired/stimulus"

// The same check as Library::SERVER_ADDRESS
const SERVER_ADDRESS = /^https?:|:\d+$|^\d+(\.\d+){3}$/i

export default class extends Controller {
  static targets = [
    "path", "kind", "pathFields", "s3Fields", "endpoint", "bucket", "folder", "serverOffer", "serverAddress",
    "seekPreviews"
  ]

  connect() {
    this.timeout = null
    this.manuallySet = false
    this.refresh()
  }

  // Also after Turbo renders the form with errors: it morphs the page, so this
  // controller stays connected while the fields change under it.
  refresh() {
    this.showFieldsForKind()
    this.offerToMoveServer()
  }

  kindChanged() {
    this.manuallySet = true
    this.showFieldsForKind()
    this.setSeekPreviewsForKind()
  }

  pathChanged() {
    if (this.manuallySet) return

    clearTimeout(this.timeout)

    const path = this.pathTarget.value.trim()
    if (!path) return

    // Client-side detection for non-HTTP schemes
    if (path.startsWith("s3://")) {
      this.setKind("s3")
      this.pathTarget.value = ""
      this.bucketTarget.value = path
      this.bucketChanged()
      this.bucketTarget.focus() // for the rest of the address, if it is being typed
      return
    }

    if (path.startsWith("/") || !path.includes("://")) {
      this.setKind("local")
      return
    }

    // For http/https, debounce and probe server
    if (path.startsWith("http://") || path.startsWith("https://")) {
      this.timeout = setTimeout(() => this.probeKind(path), 500)
    }
  }

  async probeKind(path) {
    const username = this.element.querySelector("[name='library[username]']")?.value
    const password = this.element.querySelector("[name='library[password]']")?.value
    const csrfToken = document.querySelector("meta[name='csrf-token']")?.content

    try {
      const response = await fetch("/libraries/detect_kind", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": csrfToken
        },
        body: JSON.stringify({ path, username, password })
      })

      if (response.ok) {
        const data = await response.json()
        if (!this.manuallySet) {
          this.setKind(data.kind)
        }
      }
    } catch {
      // Silently fail — user can still pick manually
    }
  }

  setKind(value) {
    this.kindTarget.value = value
    this.showFieldsForKind()
    this.setSeekPreviewsForKind()
  }

  seekPreviewsChanged() {
    this.seekPreviewsChosen = true
  }

  // The same default as Library#seek_previews. The form can't add a Jellyfin library.
  setSeekPreviewsForKind() {
    if (!this.hasSeekPreviewsTarget || this.seekPreviewsChosen) return

    this.seekPreviewsTarget.checked = this.kindTarget.value !== "s3"
  }

  showFieldsForKind() {
    const s3 = this.kindTarget.value === "s3"

    // Disabled as well as hidden, so that only the visible fields are submitted
    this.pathFieldsTarget.hidden = this.pathFieldsTarget.disabled = s3
    this.s3FieldsTarget.hidden = this.s3FieldsTarget.disabled = !s3
  }

  // Someone may paste a whole address here, such as s3://media/films
  bucketChanged() {
    const [bucket, ...folder] = this.bucketTarget.value.trim().replace(/^s3:\/\//, "").split("/")

    if (!SERVER_ADDRESS.test(bucket)) {
      this.bucketTarget.value = bucket
      if (folder.join("")) this.folderTarget.value = folder.join("/")
    }
    this.offerToMoveServer()
  }

  offerToMoveServer() {
    const server = this.misplacedServer()

    this.serverOfferTarget.hidden = !server
    this.serverAddressTarget.textContent = server?.endpoint
  }

  moveServerToEndpoint() {
    const { endpoint, bucket, folder } = this.misplacedServer()

    this.endpointTarget.value = endpoint
    this.bucketTarget.value = bucket
    this.folderTarget.value = folder
    this.offerToMoveServer()
    this.bucketTarget.focus()
  }

  // The parts of an address such as s3://127.0.0.1:8083/media/films in the bucket's
  // field, or nothing if the field holds a bucket.
  misplacedServer() {
    // After an error, the server has divided the address between the two fields
    const address = [this.bucketTarget.value, this.folderTarget.value].filter(Boolean).join("/")
    const [, scheme, host, bucket, folder] =
      address.trim().match(/^(?:s3:\/\/)?(https?:\/\/)?([^/]*)\/*([^/]*)\/*(.*)$/i)

    if (!scheme && !SERVER_ADDRESS.test(host)) return

    return { endpoint: `${scheme || "http://"}${host}`, bucket, folder }
  }
}
