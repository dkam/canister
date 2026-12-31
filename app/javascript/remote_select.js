import TomSelect from "tom-select"

const headers = () => ({
  "Content-Type": "application/json",
  "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
  "Accept": "application/json",
})

// A multi-select that searches the server as you type, and adds what isn't there
export function remoteSelect(select, { searchUrl, createUrl, ...options }) {
  const ts = new TomSelect(select, {
    plugins: ["remove_button"],
    valueField: "id",
    labelField: "name",
    searchField: "name",
    create: (input, callback) => {
      fetch(createUrl, { method: "POST", headers: headers(), body: JSON.stringify({ name: input }) })
        .then(r => r.json())
        .then(data => callback({ id: data.id, name: data.name }))
        .catch(() => callback())
    },
    load: (query, callback) => {
      if (!query.length) return callback()
      fetch(`${searchUrl}?q=${encodeURIComponent(query)}`, { headers: { "Accept": "application/json" } })
        .then(r => r.json())
        .then(data => callback(data))
        .catch(() => callback())
    },
    ...options,
  })
  keepOnRefresh(ts, select.parentElement)
  return ts
}

// When a page refreshes in place, the server's version has only the plain <select>, and
// would replace the box. The box has what was picked, and maybe something half typed,
// so leave everything around it alone.
function keepOnRefresh(ts, around) {
  const keep = (event) => {
    // Without a newElement, it's being removed for good
    if (event.target === around && event.detail.newElement) event.preventDefault()
  }
  around.addEventListener("turbo:before-morph-element", keep)
  ts.on("destroy", () => around.removeEventListener("turbo:before-morph-element", keep))
}
