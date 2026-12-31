import { Controller } from "@hotwired/stimulus"
import TomSelect from "tom-select"

// Finds a show in a form's list as you type, or takes a new title. A new show is only
// made once the form is saved.
export default class extends Controller {
  connect() {
    this.select = new TomSelect(this.element, {
      maxItems: 1,
      maxOptions: null,
      create: title => ({ value: `new:${title}`, text: title }),
      render: {
        option_create: (data, escape) => `<div class="create">+ New show called <strong>${escape(data.input)}</strong></div>`,
      },
    })
  }

  disconnect() {
    this.select?.destroy()
    this.select = null
  }
}
