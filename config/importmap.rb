pin "application"
pin "@rails/actioncable", to: "actioncable.esm.js", preload: true
pin "@hotwired/turbo-rails", to: "turbo.min.js", preload: true
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin "tom-select", to: "https://cdn.jsdelivr.net/npm/tom-select@2.4.3/+esm"
# jsdelivr's +esm bundles import their deps by absolute path
# (e.g. `from "/npm/@orchidjs/sifter@1.1.0/+esm"`), which the browser otherwise
# resolves against our own origin and 404s. Remap the /npm/ prefix to the CDN.
# It's only a prefix, so there is nothing to preload.
pin "/npm/", to: "https://cdn.jsdelivr.net/npm/", preload: false
pin "vtt_thumbnails", to: "vtt_thumbnails.js"
pin "sprite_vtt", to: "sprite_vtt.js"
pin "keep_on_refresh", to: "keep_on_refresh.js"
pin "remote_select", to: "remote_select.js"
pin "people_select", to: "people_select.js"
pin "video_time", to: "video_time.js"
pin_all_from "app/javascript/controllers", under: "controllers"
