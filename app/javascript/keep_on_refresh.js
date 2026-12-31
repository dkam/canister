// When a page refreshes in place, it's made to match the server's version, which knows
// nothing of what a script has built or somebody has half typed. This leaves an element
// and everything in it alone. Call what it returns when the element is done with.
export function keepOnRefresh(element, wanted = () => true) {
  const keep = (event) => {
    // Without a newElement, it's being removed for good
    if (event.target === element && event.detail.newElement && wanted()) event.preventDefault()
  }
  element.addEventListener("turbo:before-morph-element", keep)
  return () => element.removeEventListener("turbo:before-morph-element", keep)
}
