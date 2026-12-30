import { remoteSelect } from "remote_select"

const same = (a, b) => a.toLowerCase() === b.toLowerCase()
const count = (videos) => `${videos} ${videos === 1 ? "video" : "videos"}`

// Says enough about someone to choose between people with the same name. The alias is
// there when it's what was typed, or they'd seem to have nothing to do with it.
function describe(person, typed) {
  const words = typed.toLowerCase().split(/\s+/).filter(Boolean)
  const inName = words.every(word => person.name.toLowerCase().includes(word))
  const alias = inName ? null : person.aliases?.find(name => words.some(word => name.toLowerCase().includes(word)))
  return [alias, person.note, person.videos === undefined ? null : count(person.videos)].filter(Boolean)
}

// Picks people by any of their names, and can add a new one. Without a createUrl,
// `createItem` turns a new name into an item, and without that either there are no new people.
export function peopleSelect(select, { searchUrl, createUrl, createItem, ...options }) {
  const search = async (query) => {
    const response = await fetch(`${searchUrl}?q=${encodeURIComponent(query)}`, { headers: { "Accept": "application/json" } })
    return response.ok ? response.json() : []
  }
  const add = async (name) => {
    if (createItem) return createItem(name)
    const response = await fetch(createUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
        "Accept": "application/json",
      },
      body: JSON.stringify({ name }),
    })
    return response.ok ? response.json() : null
  }

  const ts = remoteSelect(select, {
    searchUrl,
    searchField: ["name", "aliases", "note"],
    // Or what was typed to find someone becomes the start of the next name
    onItemAdd() {
      this.setTextboxValue("")
      this.refreshOptions(false)
    },
    // An option says which alias matched, so it's drawn again for each thing typed
    onType: () => {
      ts.clearCache()
      ts.refreshOptions(false)
    },
    create: !(createUrl || createItem) ? false : (name, callback) => {
      // Someone quick can ask for a new person before the list has loaded. If anyone
      // goes by that name and wasn't on it, show them instead.
      search(name).then(async (people) => {
        const missed = people.filter(p => !ts.options[p.id] && [p.name, ...p.aliases].some(other => same(other, name)))
        if (missed.length) {
          callback()
          ts.addOptions(missed)
          ts.setTextboxValue(name)
          ts.refreshOptions(true)
        } else {
          callback(await add(name) || undefined)
        }
      }).catch(() => callback())
    },
    render: {
      option: (person, escape) => {
        const details = describe(person, ts?.lastQuery || "").map(text => ` · ${escape(text)}`).join("")
        return `<div><strong>${escape(person.name)}</strong><span class="opacity-70">${details}</span></div>`
      },
      item: (person, escape) => `<div>${escape(person.name)}</div>`,
      option_create: (data, escape) => `<div class="create">+ New person called <strong>${escape(data.input)}</strong></div>`,
    },
    ...options,
  })
  return ts
}
