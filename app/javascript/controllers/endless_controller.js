import { Controller } from "@hotwired/stimulus"

// Loads the next page of a grid before the bottom of this one comes into view, and adds
// its cards to the end. shared/_load_more is the link to it, which still works by hand.
//
// Each [data-endless-list] is filled from the one of that name in the next page. One with
// data-endless-whole is added as another block, for a layout in columns, where new cards
// would move the ones already on screen.
//
// Turbo keeps the page as it was left, so Back returns to the same place in it.
export default class extends Controller {
  static targets = ["more"]

  moreTargetConnected(more) {
    this.observer = new IntersectionObserver(entries => {
      if (entries.at(-1).isIntersecting) this.load()
    }, { rootMargin: "0px 0px 1500px 0px" })
    this.observer.observe(more)
  }

  // Also when a filter replaces the grid, and what was on its way no longer belongs in it
  moreTargetDisconnected() {
    this.observer?.disconnect()
    this.request?.abort()
    this.request = null
  }

  async load() {
    if (this.request) return

    const more = this.moreTarget
    const link = more.querySelector("a")
    const request = this.request = new AbortController()
    link.textContent = "Loading…"

    try {
      // As a frame, the page comes without the layout around it
      const response = await fetch(link.href, { headers: { "Turbo-Frame": "endless" }, signal: request.signal })
      // A redirect is to the sign-in page
      if (!response.ok || response.redirected) throw new Error(`Got ${response.status}`)
      const page = new DOMParser().parseFromString(await response.text(), "text/html")
      if (request.signal.aborted) return

      this.request = null
      page.querySelectorAll("[data-endless-list]").forEach(list => this.add(list))
      const next = page.querySelector("[data-endless-target=more]")
      next ? more.replaceWith(next) : more.remove()
      this.dispatch("loaded")
    } catch {
      if (request.signal.aborted) return
      this.request = null
      link.textContent = "Couldn’t load more. Try again"
    }
  }

  add(list) {
    const lists = [...this.element.querySelectorAll(`[data-endless-list="${list.dataset.endlessList}"]`)]
    if (!lists.length) return

    // Anything added to the library since moves the rest along, so the end of the last
    // page can be at the start of this one too
    const shown = new Set(lists.flatMap(each => [...each.children].map(address)))
    ;[...list.children].forEach(card => { if (shown.has(address(card))) card.remove() })
    if (!list.children.length) return

    "endlessWhole" in list.dataset ? lists.at(-1).after(list) : lists[0].append(...list.children)
  }
}

function address(card) {
  return (card.matches("a") ? card : card.querySelector("a"))?.getAttribute("href")
}
