import { Controller } from "@hotwired/stimulus"

const KEY = "canister-video-panel"

// The details on a video's page go below the player ("bottom") or beside it ("left"),
// where they can shrink to a strip ("hidden"). The stylesheet does the moving, so the
// video plays on.
//
// The place is an attribute on <html>, because the page refreshes in place when a picture
// arrives, and that would undo a change to the panel itself. shared/_video_panel_script
// sets it before the page is drawn.
export default class extends Controller {
  static targets = ["button"]

  move({ params: { to } }) {
    localStorage.setItem(KEY, to)
    document.documentElement.dataset.videoPanel = to
    window.scrollTo({ top: 0, behavior: "instant" })
    this.element.scrollTop = 0

    // The filmstrip and the boxes around faces measure the player when the window changes
    window.dispatchEvent(new Event("resize"))

    // The button that was pressed may have gone. preventScroll keeps the video in view.
    this.buttonTargets.find((button) => button.offsetParent)?.focus({ preventScroll: true })
  }
}
