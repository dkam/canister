import { Controller } from "@hotwired/stimulus"
import { videoTime } from "video_time"
import { keepOnRefresh } from "keep_on_refresh"

// The list of moments marked in a video: jumping to them, and adding and editing them
export default class extends Controller {
  static targets = ["form", "list", "editor"]

  // The list comes back from the server after every change, so keep the seek bar in step
  listTargetConnected(list) {
    document.getElementById("video-player")?.setAttribute("data-player-markers-value", list.dataset.items)
  }

  // Without this, typing a title would set off the player's keyboard shortcuts
  editorTargetConnected(editor) {
    editor.querySelector("input[type=text]").focus()
    // A page refresh has no editor in it, and would throw away what's being typed
    keepOnRefresh(editor.parentElement, () => editor.isConnected)
  }

  seek({ params }) {
    document.dispatchEvent(new CustomEvent("canister:go-to-marker", { detail: { id: params.id } }))
  }

  // From the button: stop and describe it
  add() {
    this._player()?.pause()
    this._create({ edit: true })
  }

  // From the keyboard: carry on watching
  mark() {
    this._create({ edit: false })
  }

  useCurrentTime({ params }) {
    document.getElementById(params.input).value = this._format(this._time())
  }

  closeEditor() {
    this.element.querySelector("#marker-editor").replaceChildren()
  }

  _create({ edit }) {
    const { seconds, edit: editing } = this.formTarget.elements
    seconds.value = this._time()
    editing.value = edit ? "1" : ""
    this.formTarget.requestSubmit()
  }

  _time() {
    const video = document.querySelector("#video-player video")
    return video ? videoTime(video) : 0
  }

  _format(time) {
    const tenths = Math.round(time * 10)
    const hours = Math.floor(tenths / 36000)
    const minutes = Math.floor(tenths / 600) % 60
    const seconds = ((tenths % 600) / 10).toFixed(1).padStart(4, "0")
    return hours ? `${hours}:${String(minutes).padStart(2, "0")}:${seconds}` : `${minutes}:${seconds}`
  }

  _player() {
    const video = document.querySelector("#video-player video")
    return video && window.videojs?.getPlayer(video)
  }
}
