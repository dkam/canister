import TomSelect from "tom-select"
import { keepOnRefresh } from "keep_on_refresh"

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
  // The server's version has only the plain <select>
  ts.on("destroy", keepOnRefresh(select.parentElement))
  return ts
}
