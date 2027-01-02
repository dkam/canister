import { Controller } from "@hotwired/stimulus"
import { vttThumbnails } from "vtt_thumbnails"
import { videoTime } from "video_time"

// How long the next episode waits, to let someone say no
const NEXT_AFTER = 10

const PLAYBACK_RATES = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

export default class extends Controller {
  static values = {
    streams: { type: Array, default: [] },
    poster: String,
    vtt: String,
    spriteVtt: String,
    videoId: String,
    start: Number,
    problemUrl: String, // where to report a stream that stops
    watchUrl: String, // where to save the position. Not set on a marker's own page.
    resume: Number, // where they stopped last time, or 0
    until: Number, // set on a marker's own page, where only start to until plays
    nextUrl: String, // the episodes on either side of this one
    previousUrl: String,
    title: String,
    markers: { type: Array, default: [] },
    audioChoices: { type: Array, default: [] }, // the audio tracks, if there are several
    audioScope: String, // the show or video that a choice of audio is remembered for
    audioUrl: String, // where to ask for them, if they aren't known yet
    loopMarkers: Boolean, // the "Loop markers by default" setting
  }

  static targets = ["overlay", "playBtn", "unavailable", "upNext", "countdown", "playNext", "quickTags"]

  connect() {
    const videoEl = this.element.querySelector("video")
    if (!videoEl) return

    if (!window.videojs) {
      console.error("Video.js not loaded")
      return
    }

    // Connect-once wiring — independent of whether a player gets built, so it
    // survives navigating between playable and unavailable videos.
    this._boundKeydown = this._handleKeydown.bind(this)
    document.addEventListener("keydown", this._boundKeydown)

    // A page refreshing itself is a visit too, but nobody is leaving
    this._boundBeforeVisit = ({ detail: { url } }) => {
      if (this.player && url !== window.location.href) this.player.pause()
    }
    document.addEventListener("turbo:before-visit", this._boundBeforeVisit)

    // A new thumbnail refreshes the page in place. Video.js has wrapped the <video> in
    // elements that the server knows nothing about, so the refresh would take out the
    // one that's playing, and leave its sound with no picture.
    this._boundBeforeMorph = (event) => this._keepPlayer(event)
    this.element.addEventListener("turbo:before-morph-element", this._boundBeforeMorph)

    this._boundBeforeCache = () => this._teardown()
    document.addEventListener("turbo:before-cache", this._boundBeforeCache)

    // The last chance to save when the tab is closed, or a phone switches app
    this._boundPageHide = () => this._savePosition()
    window.addEventListener("pagehide", this._boundPageHide)
    document.addEventListener("visibilitychange", this._boundPageHide)

    this._hideMiniPlayer()
    this._saveInterval = setInterval(() => this._savePosition(), 10000)

    this._connected = true
    this._render()
  }

  // Build the player, swap its source, or show the "unavailable" notice
  // depending on whether the current video has a playable stream. Called on
  // connect and whenever the streams value changes (Turbo navigation).
  _render() {
    this._audioTracks = this.audioChoicesValue
    this._audio = this._rememberedAudio()
    this._streams = this._playableStreams(this.element.querySelector("video"))
    const first = this._streams[0]

    if (!first) {
      if (this.player) {
        this.player.pause()
        this.player.reset()
      }
      this._showUnavailable()
      return
    }

    this._hideUnavailable()
    if (this.player) {
      this._reloadSource(first)
    } else {
      this._buildPlayer(first)
    }
  }

  _buildPlayer(first) {
    const videoEl = this.element.querySelector("video")
    this._sourceIndex = 0

    const shouldAutoplay = !!sessionStorage.getItem("canister-autoplay")
    if (shouldAutoplay) sessionStorage.removeItem("canister-autoplay")

    this.player = window.videojs(videoEl, {
      controls: true,
      autoplay: shouldAutoplay,
      preload: shouldAutoplay ? "auto" : "metadata",
      fill: true, // the stylesheet sizes it, by --video-shape
      responsive: true,
      poster: this.posterValue,
      sources: [{ src: first.url, type: first.mime_type }],
      playbackRates: PLAYBACK_RATES,
    })

    this.player.on("error", () => this._tryNextSource())
    this.player.on("loadedmetadata", () => {
      this._shapePlayer()
      this._checkVideoDecoded()
    })
    this._attachSeekHandler(first)

    // Picking up partway through, or seeking before pressing play, would otherwise
    // leave the thumbnail up, which is from another moment
    this.player.on("seeked", () => { if (this.player.currentTime() > 0) this.player.hasStarted(true) })

    if (this.vttValue) {
      this.player.addRemoteTextTrack({
        kind: "chapters",
        src: this.vttValue,
        default: true
      }, false)
    }

    // Sprite thumbnails
    if (this.spriteVttValue) {
      this._vttThumbnails = vttThumbnails(this.player, { src: this.spriteVttValue })
    }

    // Go where the link said to, or carry on from last time
    const startAt = this.hasStartValue ? this.startValue : this.resumeValue
    if (startAt) {
      this.player.one("loadedmetadata", () => {
        this.player.currentTime(startAt)
      })
    }

    this._followMarker()

    // Restore persisted volume
    this._restoreVolume()

    // Save volume on change
    this.player.on("volumechange", () => this._persistVolume())

    // Media Session API
    this.player.on("play", () => this._updateMediaSession())

    // Opening a page isn't watching, so nothing is saved until it plays
    this.player.on("playing", () => { this._watched = true })
    this.player.on(["pause", "ended"], () => this._savePosition())

    // Auto-navigate on ended
    this.player.on("ended", () => this._onEnded())
    // Someone who goes back into the video isn't finished with it
    this.player.on(["play", "seeking"], () => this.cancelNext())
    if (this.hasUpNextTarget) this.player.el().appendChild(this.upNextTarget)
    if (this.hasQuickTagsTarget) this.player.el().appendChild(this.quickTagsTarget)

    // Stall recovery — if the player sits in "waiting" too long on an HLS
    // source, rebuild the source and resume at currentTime. Catches the
    // VHS/Safari stall mode where seeking won't unstick the player.
    this._setupStallRecovery(first)

    // Compute nav URLs from client-side queue
    this._navUrls = this._getNavUrls()

    // Add prev/next buttons to control bar
    this._addNavButtons()

    // Overlay visibility
    this._setupOverlay()

    this._addAudioMenu()
    if (this.audioUrlValue) this._learnAudio()

    // Markers drawn on the seek bar
    this._addTimelineMarkers()

    // Let companion controllers (scrubber, etc.) hook into this player instance
    this._announcePlayer()
  }

  // The page starts with the shape in the database, which can be missing, or sideways
  // for a video that was filmed on a phone
  _shapePlayer() {
    const [width, height] = [this.player.videoWidth(), this.player.videoHeight()]
    if (width && height) this.element.style.setProperty("--video-shape", `${width} / ${height}`)
  }

  // The previews can be built while the video is open
  showSeekPreviews({ detail: { src } }) {
    if (this.spriteVttValue || this.hasUntilValue) return

    this.spriteVttValue = src
    if (this.player) this._vttThumbnails = vttThumbnails(this.player, { src })
  }

  _showUnavailable() {
    if (this.posterValue) {
      if (this.player) {
        this.player.poster(this.posterValue)
      } else {
        const videoEl = this.element.querySelector("video")
        if (videoEl) videoEl.setAttribute("poster", this.posterValue)
      }
    }
    if (this.hasOverlayTarget) this.overlayTarget.classList.remove("player-overlay--visible")
    if (this.hasUnavailableTarget) this.unavailableTarget.style.display = "flex"
  }

  _hideUnavailable() {
    if (this.hasUnavailableTarget) this.unavailableTarget.style.display = "none"
  }

  _announcePlayer() {
    document.dispatchEvent(new CustomEvent("canister:player-ready", {
      detail: { player: this.player, videoId: this.videoIdValue }
    }))
  }

  // --- Timeline markers on the seek bar ---

  _addTimelineMarkers() {
    if (!this.player) return
    this.player.ready(() => {
      const duration = this.player.duration()
      if (duration && isFinite(duration)) {
        this._renderMarkers()
      } else {
        this.player.one("loadedmetadata", () => this._renderMarkers())
      }
    })
  }

  _renderMarkers() {
    if (!this.player) return
    const holder = this.player.el().querySelector(".vjs-progress-holder")
    if (!holder) return

    const duration = this.player.duration()
    if (!duration || !isFinite(duration)) return

    holder.querySelectorAll(".vjs-marker, .vjs-marker-label").forEach((el) => el.remove())
    if (!this.markersValue.length) return

    const pct = (t) => Math.max(0, Math.min(1, t / duration)) * 100
    const label = document.createElement("div")
    label.className = "vjs-marker-label"
    label.hidden = true

    const draw = (marker, className) => {
      const el = document.createElement("div")
      el.className = `vjs-marker ${className}`
      el.style.left = `${pct(marker.seconds)}%`
      el.style.backgroundColor = marker.color
      // Keep the press from reaching the seek bar, which would seek to the pointer
      for (const press of ["mousedown", "touchstart"]) el.addEventListener(press, (e) => e.stopPropagation(), { passive: true })
      el.addEventListener("click", (e) => {
        e.stopPropagation()
        this._jumpTo(marker)
      })
      el.addEventListener("pointerenter", () => this._labelMarker(label, el, marker.title))
      el.addEventListener("pointerleave", () => { label.hidden = true })
      holder.appendChild(el)
      return el
    }

    const isRange = (m) => m.end_seconds != null && m.end_seconds > m.seconds
    this.markersValue.filter((m) => !isRange(m)).forEach((m) => draw(m, "vjs-marker-dot"))

    // Ranges sit above the seek bar, each on the lowest row that's free
    const rowEnds = []
    // A marker's own page has nothing else to tell it apart from
    if (this.hasUntilValue) return

    this.markersValue.filter(isRange).sort((a, b) => a.seconds - b.seconds).forEach((m) => {
      let row = rowEnds.findIndex((end) => end <= m.seconds)
      if (row < 0) row = rowEnds.length
      rowEnds[row] = m.end_seconds

      const bar = draw(m, "vjs-marker-range")
      bar.style.width = `${Math.max(0.3, pct(m.end_seconds) - pct(m.seconds))}%`
      bar.style.setProperty("--row", row)
      bar.classList.toggle("vjs-marker-looping", m.id === this._loopId)
    })
    holder.appendChild(label)
  }

  // Centred over the marker, but never past either end of the seek bar
  _labelMarker(label, marker, text) {
    label.textContent = text
    label.hidden = false
    const middle = marker.offsetLeft + marker.offsetWidth / 2
    const furthest = label.parentElement.offsetWidth - label.offsetWidth
    label.style.left = `${Math.max(0, Math.min(middle - label.offsetWidth / 2, furthest))}px`
    label.style.bottom = `${label.parentElement.offsetHeight - marker.offsetTop + 6}px`
  }

  // The markers controller passes these on whenever one changes
  markersValueChanged() {
    if (!this._connected) return
    if (this._loopId && !this._loopedMarker()) this._setLoop(null)
    this._renderMarkers()
  }

  // --- Playing one marker, or repeating one ---

  // From a marker's loop button
  toggleMarkerLoop({ detail: { id } }) {
    if (!this.player) return
    if (this._loopId === id) return this._setLoop(null)

    this._setLoop(id)
    const { seconds, end_seconds } = this._loopedMarker()
    const time = this._time()
    if (time < seconds || time >= end_seconds) this._goTo(seconds)
    this.player.play()
  }

  // From the list of markers
  goToMarker({ detail: { id } }) {
    const marker = this.markersValue.find((m) => m.id === id)
    if (!this.player || !marker) return

    this._jumpTo(marker)
    this.player.play()
  }

  _jumpTo(marker) {
    if (this.loopMarkersValue && marker.end_seconds != null) this._setLoop(marker.id)
    this._goTo(marker.seconds)
  }

  _setLoop(id) {
    this._loopId = id
    this.element.dataset.looping = id || ""
    document.dispatchEvent(new CustomEvent("canister:looping"))
    this._renderMarkers()
  }

  _loopedMarker() {
    return this.markersValue.find((m) => m.id === this._loopId && m.end_seconds != null)
  }

  // The part of the video to stay in, if any
  _stretch() {
    const marker = this._loopedMarker()
    if (marker) return { from: marker.seconds, to: marker.end_seconds }
    if (this.hasUntilValue) return { from: this.startValue, to: this.untilValue }
  }

  _followMarker() {
    const player = this.player
    // Every frame, because timeupdate is up to a quarter of a second late, which
    // is long enough to see the next shot
    const follow = () => {
      if (this.player !== player || player.paused()) return
      this._checkStretch()
      this._followFrame = requestAnimationFrame(follow)
    }
    player.on("play", () => {
      cancelAnimationFrame(this._followFrame)
      this._followFrame = requestAnimationFrame(follow)
    })
    player.on("timeupdate", () => this._checkStretch()) // frames stop in a background tab
    player.on("seeked", () => this._checkSeek())
    player.on("ended", () => this._endStretch()) // for one that runs to the end of the video

    if (this.hasUntilValue) {
      this._addMarkerSeekBar()
      const [marker] = this.markersValue
      if (this.loopMarkersValue && marker.end_seconds != null) this._setLoop(marker.id)
    }
  }

  _checkStretch() {
    const stretch = this._stretch()
    if (!stretch || this.player.paused() || this.player.seeking()) return

    const time = this._time()
    if (time < stretch.to) this._stretchDone = false
    // Well past the end is someone seeking there, which _checkSeek deals with
    else if (time < stretch.to + 1 || this.hasUntilValue) this._endStretch()
  }

  // Loops, or stops. Playing on after a stop starts the marker again.
  _endStretch() {
    const stretch = this._stretch()
    if (!stretch) return

    if (this._loopId || this._stretchDone) {
      this._stretchDone = false
      this._goTo(stretch.from)
      this.player.play()
    } else {
      this._stretchDone = true
      this.player.pause()
    }
  }

  // Going somewhere else in the video ends a loop. A marker's own page has nowhere else to go.
  _checkSeek() {
    const stretch = this._stretch()
    if (!stretch) return

    // Transcoded streams start on a whole second, so can land just before the marker
    const time = this._time()
    const before = time < stretch.from - 1
    if (!before && time <= stretch.to + 0.05) return

    if (!this.hasUntilValue) this._setLoop(null)
    else if (before || this._loopId) this._goTo(stretch.from)
    else {
      this._stretchDone = true
      this.player.pause()
      this._goTo(stretch.to)
    }
  }

  // Stands in for the seek bar, on which a few seconds of a film is too small to use
  _addMarkerSeekBar() {
    const { progressControl, remainingTimeDisplay } = this.player.controlBar
    const bar = document.createElement("input")
    Object.assign(bar, { type: "range", min: this.startValue, max: this.untilValue, step: 0.05, value: this.startValue, className: "vjs-marker-seek" })
    bar.setAttribute("aria-label", "Position in the marker")
    bar.addEventListener("input", () => this._goTo(parseFloat(bar.value)))
    bar.addEventListener("change", () => bar.blur()) // so the keyboard shortcuts work again
    progressControl.el().before(bar)
    progressControl.hide()
    remainingTimeDisplay?.hide()

    this.player.on(["timeupdate", "seeked"], () => {
      if (!this.player.seeking()) bar.value = this._time()
    })
  }

  _time() {
    return videoTime(this.player.el().querySelector("video"))
  }

  // To a time in the film, even from a transcoded stream that began partway through it
  _goTo(time) {
    const offset = this._time() - this.player.el().querySelector("video").currentTime
    if (offset > 0 && time < offset) this._startStreamAt(this._streams[this._sourceIndex].url, time)
    else this.player.currentTime(time - offset)
  }

  _keepPlayer(event) {
    if (event.target !== this.element || !this.player) return

    const { newElement } = event.detail
    if (newElement?.dataset?.playerVideoIdValue === this.videoIdValue) event.preventDefault()
  }

  disconnect() {
    document.removeEventListener("keydown", this._boundKeydown)
    document.removeEventListener("turbo:before-visit", this._boundBeforeVisit)
    this.element.removeEventListener("turbo:before-morph-element", this._boundBeforeMorph)
    document.removeEventListener("turbo:before-cache", this._boundBeforeCache)
    window.removeEventListener("pagehide", this._boundPageHide)
    document.removeEventListener("visibilitychange", this._boundPageHide)
    clearInterval(this._saveInterval) // set in connect() even when no player was built
    this._teardown()
  }

  _teardown() {
    if (!this.player) return

    clearInterval(this._saveInterval)
    clearTimeout(this._endedTimeout)
    this._takeBackParts()
    clearTimeout(this._overlayTimeout)
    clearTimeout(this._stallTimeout)
    cancelAnimationFrame(this._followFrame)
    this._savePosition()

    if (this._vttThumbnails) {
      this._vttThumbnails.destroy()
      this._vttThumbnails = null
    }

    if (!this.hasUntilValue) {
      document.dispatchEvent(new CustomEvent("canister:playing", {
        detail: {
          videoId: this.videoIdValue,
          title: this.titleValue,
          url: window.location.href,
          time: this.player.currentTime()
        }
      }))
    }

    this._loopId = null
    delete this.element.dataset.looping
    this.player.dispose()
    this.player = null
  }

  // Triggered by Turbo when the data attribute updates (video-to-video navigation).
  // The initial fire happens before connect(), so defer to connect()'s own render.
  streamsValueChanged() {
    if (!this._connected) return
    this._render()
  }

  _reloadSource(first) {
    this._sourceIndex = 0
    this._stallSource = first
    this._stallAttempts = 0
    clearTimeout(this._stallTimeout)

    this.player.off("seeking")
    this.player.src([{ src: first.url, type: first.mime_type }])
    this.player.poster(this.posterValue)
    this.player.load()
    this._attachSeekHandler(first)

    const resumeAt = this.resumeValue
    if (resumeAt) this.player.one("loadedmetadata", () => this.player.currentTime(resumeAt))

    this._updateMediaSession()

    // Update sprite thumbnails on navigation
    if (this._vttThumbnails && this.spriteVttValue) {
      this._vttThumbnails.updateSrc(this.spriteVttValue)
    }

    // Re-render markers for the new video once its metadata loads
    this.player.one("loadedmetadata", () => this._renderMarkers())
  }

  // --- Public actions for overlay buttons ---

  togglePlay() {
    if (!this.player) return
    this.player.paused() ? this.player.play() : this.player.pause()
  }

  // From the buttons on a film's page, which cover the player until it plays
  playFrom({ detail: { restart } }) {
    if (!this.player) return
    restart ? this.restart() : this.player.play()
  }

  skipBack() {
    if (!this.player) return
    this.player.currentTime(Math.max(0, this.player.currentTime() - 10))
  }

  skipForward() {
    if (!this.player) return
    this.player.currentTime(Math.min(this.player.duration(), this.player.currentTime() + 10))
  }

  restart() {
    if (!this.player) return
    if (this.hasUntilValue) {
      this._goTo(this.startValue)
      this.player.play()
      return
    }
    this.player.currentTime(0)
    this.player.play()
  }

  // --- Keyboard Shortcuts ---

  _handleKeydown(e) {
    // Ignore when typing in form elements
    const tag = e.target.tagName.toLowerCase()
    if (tag === "input" || tag === "textarea" || tag === "select") return
    if (e.target.isContentEditable) return
    if (!this.player) return
    if (this.hasUpNextTarget && this.upNextTarget.contains(e.target)) return // so space presses its buttons

    const key = e.key
    let handled = true

    switch (key) {
      case " ":
      case "k":
        this.togglePlay()
        break
      case "m":
        this.player.muted(!this.player.muted())
        break
      case "f":
        this.player.isFullscreen() ? this.player.exitFullscreen() : this.player.requestFullscreen()
        break
      case "ArrowLeft":
        this._skip(e, -1)
        break
      case "ArrowRight":
        this._skip(e, 1)
        break
      case "ArrowUp":
        e.preventDefault()
        this.player.volume(Math.min(1, this.player.volume() + 0.1))
        break
      case "ArrowDown":
        e.preventDefault()
        this.player.volume(Math.max(0, this.player.volume() - 0.1))
        break
      case "[":
        this._skipPercent(-0.1)
        break
      case "]":
        this._skipPercent(0.1)
        break
      case "<":
        this._changeRate(-1)
        break
      case ">":
        this._changeRate(1)
        break
      case "l":
        if (!this.hasUntilValue) this.player.loop(!this.player.loop())
        else if (this.markersValue[0].end_seconds != null) this.toggleMarkerLoop({ detail: { id: this.markersValue[0].id } })
        break
      case "n":
        this._navigateNext()
        break
      case "p":
        this._navigatePrev()
        break
      case "r":
        this.restart()
        break
      case "b":
        // Leave the browser's own shortcut alone
        if (e.ctrlKey || e.metaKey) return
        document.dispatchEvent(new CustomEvent("canister:mark"))
        this.player.userActive(true) // so the new marker can be seen on the seek bar
        break
      default:
        if (key >= "0" && key <= "9") {
          const pct = parseInt(key) / 10
          this.player.currentTime(this.player.duration() * pct)
        } else {
          handled = false
        }
    }

    if (handled) e.preventDefault()
  }

  _skip(e, direction) {
    let seconds = 10
    if (e.shiftKey) seconds = 5
    if (e.ctrlKey || e.metaKey) seconds = 60
    const newTime = this.player.currentTime() + (seconds * direction)
    this.player.currentTime(Math.max(0, Math.min(this.player.duration(), newTime)))
  }

  _skipPercent(pct) {
    const newTime = this.player.currentTime() + (this.player.duration() * pct)
    this.player.currentTime(Math.max(0, Math.min(this.player.duration(), newTime)))
  }

  _changeRate(direction) {
    const current = this.player.playbackRate()
    const idx = PLAYBACK_RATES.indexOf(current)
    const newIdx = Math.max(0, Math.min(PLAYBACK_RATES.length - 1, idx + direction))
    this.player.playbackRate(PLAYBACK_RATES[newIdx])
  }

  // --- Volume Persistence ---

  _restoreVolume() {
    const vol = localStorage.getItem("canister-volume")
    const muted = localStorage.getItem("canister-muted")
    if (vol !== null) this.player.volume(parseFloat(vol))
    if (muted !== null) this.player.muted(muted === "true")
  }

  _persistVolume() {
    localStorage.setItem("canister-volume", this.player.volume())
    localStorage.setItem("canister-muted", this.player.muted())
  }

  // --- Audio tracks ---

  // What was picked for this show last time, or else the file's own default. Each
  // episode is another file, so it goes by the name and then by the language.
  _rememberedAudio() {
    const choices = this._audioTracks
    let picked
    try { picked = JSON.parse(localStorage.getItem(`canister-audio-${this.audioScopeValue}`)) } catch {}
    return (picked && (choices.find((c) => c.label === picked.label) || choices.find((c) => c.language && c.language === picked.language))) ||
      choices.find((c) => c.default)
  }

  _addAudioMenu() {
    const choices = this._audioTracks
    const { controlBar } = this.player
    controlBar.removeChild("audioTrackButton") // Safari's own, for the original file only
    if (this._audioButton) controlBar.removeChild(this._audioButton)
    this._audioButton = null
    if (!choices.length) return

    const MenuButton = window.videojs.getComponent("MenuButton")
    const MenuItem = window.videojs.getComponent("MenuItem")
    const controller = this
    class AudioButton extends MenuButton {
      buildCSSClass() { return `vjs-audio-button ${super.buildCSSClass()}` }
      buildWrapperCSSClass() { return `vjs-audio-button ${super.buildWrapperCSSClass()}` }

      createItems() {
        return choices.map((choice) => {
          const item = new MenuItem(this.player(), { label: choice.label, selectable: true, selected: choice === controller._audio })
          item.on(["click", "tap"], () => {
            this.items.forEach((other) => other.selected(other === item))
            controller._pickAudio(choice)
          })
          return item
        })
      }
    }
    this._audioButton = new AudioButton(this.player)
    this._audioButton.controlText("Audio")
    const fullscreen = controlBar.children().indexOf(controlBar.getChild("fullscreenToggle"))
    controlBar.addChild(this._audioButton, {}, fullscreen < 0 ? undefined : fullscreen)
  }

  // Each track has streams of its own, so changing it means a new source at the same place
  _pickAudio(choice) {
    localStorage.setItem(`canister-audio-${this.audioScopeValue}`, JSON.stringify({ label: choice.label, language: choice.language }))
    if (choice !== this._audio) this._switchAudio(choice)
  }

  _switchAudio(choice) {
    const before = this._streams[this._sourceIndex]
    const time = this._time() || (this.hasStartValue ? this.startValue : this.resumeValue)
    const wasPlaying = !this.player.paused()

    this._audio = choice
    this._streams = this._playableStreams(this.player.el().querySelector("video"))
    // One that failed before would fail again
    this._sourceIndex = Math.max(0, this._streams.findIndex((s) => s.seek_mode === before?.seek_mode))
    const source = this._streams[this._sourceIndex]
    if (!source) return

    clearTimeout(this._stallTimeout)
    this._stallSource = source
    this._stallAttempts = 0
    this.player.error(null)
    this.player.off("seeking")
    this.player.src([{ src: source.url, type: source.mime_type }])
    this._attachSeekHandler(source)
    if (time > 0) this.player.one("loadedmetadata", () => this.player.currentTime(time))
    if (wasPlaying) this.player.play()
  }

  async _learnAudio() {
    const player = this.player
    const choices = await fetch(this.audioUrlValue).then((r) => r.ok ? r.json() : []).catch(() => [])
    if (this.player !== player || !choices.length) return

    this._audioTracks = choices
    const remembered = this._rememberedAudio()
    // What's playing is the default already, unless the browser can't play that from the file
    if (remembered.default && remembered.streams.length === this.streamsValue.length) this._audio = remembered
    else this._switchAudio(remembered)
    this._addAudioMenu()
  }

  // --- Queue-based Next/Prev Navigation ---

  _loadQueue() {
    try {
      const raw = sessionStorage.getItem("canister-queue")
      return raw ? JSON.parse(raw) : null
    } catch { return null }
  }

  _getNavUrls() {
    if (this.hasUntilValue) return { inQueue: false }
    // An episode leads to the next one, whatever was in the grid it was opened from
    if (this.nextUrlValue || this.previousUrlValue) {
      return { inQueue: true, prev: this.previousUrlValue || null, next: this.nextUrlValue || null }
    }

    const queue = this._loadQueue()
    if (!queue || !queue.ids) return { inQueue: false }

    const videoId = this.videoIdValue
    const idx = queue.ids.indexOf(videoId)
    console.debug("[queue]", { videoId, idx, queueLength: queue.ids.length, first: queue.ids[0], last: queue.ids[queue.ids.length - 1] })
    if (idx === -1) return { inQueue: false }

    return {
      inQueue: true,
      prev: idx > 0 ? `/videos/${queue.ids[idx - 1]}` : null,
      next: idx < queue.ids.length - 1 ? `/videos/${queue.ids[idx + 1]}` : null
    }
  }

  _navigateNext() {
    if (this._navUrls.next) {
      this._stopAndNavigate(this._navUrls.next)
    }
  }

  _navigatePrev() {
    if (this._navUrls.prev) {
      this._stopAndNavigate(this._navUrls.prev)
    }
  }

  _stopAndNavigate(url) {
    if (this.player) {
      this._savePosition()
      this.player.pause()
      this._takeBackParts()
      this.player.dispose()
      this.player = null
    }
    sessionStorage.setItem("canister-autoplay", "1")
    window.Turbo.visit(url)
  }

  // --- Stall recovery ---

  _setupStallRecovery(source) {
    this._stallSource = source
    this._stallAttempts = 0

    const arm = () => {
      clearTimeout(this._stallTimeout)
      if (this.player.paused() || this.player.ended()) return
      this._stallArmedAt = this.player.currentTime()
      this._stallTimeout = setTimeout(() => this._recoverStall(), 8000)
    }

    const cancel = () => clearTimeout(this._stallTimeout)

    this.player.on("waiting", arm)
    this.player.on("stalled", arm)
    this.player.on("playing", () => { cancel(); this._stallAttempts = 0 })
    this.player.on("pause", cancel)
    this.player.on("ended", cancel)
  }

  _recoverStall() {
    if (!this.player || this.player.paused() || this.player.ended()) return
    // "stalled" only means that nothing is arriving, which is normal with plenty
    // buffered, and "playing" never follows it if the video didn't stop
    const source = this._stallSource
    if (this.player.readyState() >= 3 && (source.play_type || this.player.currentTime() !== this._stallArmedAt)) return
    if (this._stallAttempts >= 3) {
      console.warn("Player stall: giving up after 3 recovery attempts")
      this._reportProblem("gave_up", source)
      return
    }
    this._stallAttempts += 1

    // A rebuilt source that never loaded says 0, so go by where the first one stopped
    const resumeAt = this._time() || (this._stallAttempts > 1 ? this._stallResumeAt : 0)
    this._stallResumeAt = resumeAt
    console.warn(`Player stall at ${resumeAt.toFixed(1)}s — rebuilding source (attempt ${this._stallAttempts})`)
    this._reportProblem("stalled", source, { position: resumeAt })

    if (source.seek_mode === "timestamp") return this._startStreamAt(source.url, resumeAt)

    this.player.off("seeking")
    this.player.src([{ src: source.url, type: source.mime_type }])
    this._attachSeekHandler(source)
    this.player.one("loadedmetadata", () => this.player.currentTime(resumeAt))
    // Straight away: Video.js puts the thumbnail back if a source loads while paused
    this.player.play()
  }

  // Only the browser knows that a stream stopped, so tell the server, which reports it
  // with its own errors. No addresses: they can be signed.
  _reportProblem(kind, source, details = {}) {
    if (!this.hasProblemUrlValue) return

    const time = this.player.currentTime()
    const buffered = this.player.buffered()
    let ahead = 0
    for (let i = 0; i < buffered.length; i++) {
      if (time >= buffered.start(i) && time <= buffered.end(i)) ahead = buffered.end(i) - time
    }
    fetch(this.problemUrlValue, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
      },
      body: JSON.stringify({
        kind,
        stream: source.label,
        position: this._time(),
        buffered: ahead,
        ready_state: this.player.readyState(),
        attempt: this._stallAttempts,
        ...details,
      }),
      keepalive: true,
    }).catch(() => {}) // the connection may be what's wrong
  }

  playNext() {
    this.cancelNext()
    this._navigateNext()
  }

  cancelNext() {
    clearInterval(this._nextInterval)
    if (this.hasUpNextTarget) this.upNextTarget.hidden = true
  }

  // Disposing of the player would take it along
  _takeBackParts() {
    this.cancelNext()
    if (this.hasUpNextTarget) this.element.appendChild(this.upNextTarget)
    if (this.hasQuickTagsTarget) this.element.appendChild(this.quickTagsTarget)
  }

  _offerNext() {
    this.cancelNext()
    let left = NEXT_AFTER
    const count = () => { this.countdownTarget.textContent = `Next in ${left} second${left === 1 ? "" : "s"}` }
    count()
    this.upNextTarget.hidden = false
    this.playNextTarget.focus({ preventScroll: true })
    this._nextInterval = setInterval(() => {
      left -= 1
      left > 0 ? count() : this.playNext()
    }, 1000)
  }

  _onEnded() {
    if (this.hasUpNextTarget) return this._offerNext()
    if (this._navUrls.next) {
      this._endedTimeout = setTimeout(() => this._navigateNext(), 3000)
    }
  }

  _addNavButtons() {
    const Button = window.videojs.getComponent("Button")

    // Restart-from-beginning is always available, even when there's no queue.
    const restartBtn = new Button(this.player, {
      clickHandler: () => this.restart()
    })
    restartBtn.addClass("vjs-restart")
    restartBtn.controlText("Restart from beginning (r)")
    restartBtn.el().innerHTML = '<span class="vjs-icon-placeholder" aria-hidden="true">&#x21BA;</span>'
    this.player.controlBar.addChild(restartBtn, {}, 0)

    if (!this._navUrls.inQueue) return

    const prevBtn = new Button(this.player, {
      clickHandler: () => { if (this._navUrls.prev) this._navigatePrev() }
    })
    prevBtn.addClass("vjs-nav-prev")
    prevBtn.controlText("Previous video")
    prevBtn.el().innerHTML = '<span class="vjs-icon-placeholder" aria-hidden="true">&#9664;&#9664;</span>'
    if (!this._navUrls.prev) prevBtn.disable()
    this.player.controlBar.addChild(prevBtn, {}, 0)

    const nextBtn = new Button(this.player, {
      clickHandler: () => { if (this._navUrls.next) this._navigateNext() }
    })
    nextBtn.addClass("vjs-nav-next")
    nextBtn.controlText("Next video")
    nextBtn.el().innerHTML = '<span class="vjs-icon-placeholder" aria-hidden="true">&#9654;&#9654;</span>'
    if (!this._navUrls.next) nextBtn.disable()
    // Insert after prev/restart and play button
    this.player.controlBar.addChild(nextBtn, {}, 3)
  }

  // --- Big Center Overlay ---

  _setupOverlay() {
    if (!this.hasOverlayTarget) return

    const overlay = this.overlayTarget
    let timeout

    const showOverlay = () => {
      overlay.classList.add("player-overlay--visible")
      clearTimeout(timeout)
      timeout = setTimeout(() => overlay.classList.remove("player-overlay--visible"), 2500)
    }

    this.element.addEventListener("mousemove", showOverlay)
    this.element.addEventListener("touchstart", showOverlay, { passive: true })

    // Hide when playing, show when paused; toggle play/pause icon
    this.player.on("pause", () => {
      overlay.classList.add("player-overlay--visible")
      clearTimeout(timeout)
      this._updatePlayBtnIcon(true)
    })
    this.player.on("play", () => {
      timeout = setTimeout(() => overlay.classList.remove("player-overlay--visible"), 1000)
      this._updatePlayBtnIcon(false)
    })

    this._overlayTimeout = timeout
  }

  _updatePlayBtnIcon(paused) {
    if (!this.hasPlayBtnTarget) return
    const btn = this.playBtnTarget
    const playIcon = btn.querySelector(".play-icon")
    const pauseIcon = btn.querySelector(".pause-icon")
    if (playIcon) playIcon.style.display = paused ? "" : "none"
    if (pauseIcon) pauseIcon.style.display = paused ? "none" : ""
  }

  // --- Media Session API ---

  _updateMediaSession() {
    if (!("mediaSession" in navigator)) return

    navigator.mediaSession.metadata = new MediaMetadata({
      title: this.titleValue,
      artwork: this.posterValue ? [{ src: this.posterValue }] : []
    })

    navigator.mediaSession.setActionHandler("play", () => this.player.play())
    navigator.mediaSession.setActionHandler("pause", () => this.player.pause())
    navigator.mediaSession.setActionHandler("seekbackward", () => this.skipBack())
    navigator.mediaSession.setActionHandler("seekforward", () => this.skipForward())
    navigator.mediaSession.setActionHandler("previoustrack", () => this._navigatePrev())
    navigator.mediaSession.setActionHandler("nexttrack", () => this._navigateNext())
  }

  // --- Existing private methods ---

  // Direct streams carry the file's container and codecs. Asking first matters:
  // a browser missing just one decoder may raise no error, and play the file
  // silently or with a black picture instead.
  _playableStreams(videoEl) {
    return (this._audio?.streams || this.streamsValue).filter(s => !s.play_type || videoEl.canPlayType(s.play_type) !== "")
  }

  // Catches a browser that claimed support but then decoded only the audio
  _checkVideoDecoded() {
    const current = this._streams[this._sourceIndex]
    if (current?.play_type && !this.player.videoWidth()) this._tryNextSource()
  }

  _tryNextSource() {
    const streams = this._streams
    const failed = streams[this._sourceIndex || 0]
    const code = this.player.error()?.code
    this._sourceIndex = (this._sourceIndex || 0) + 1

    if (this._sourceIndex >= streams.length) {
      console.error("All stream sources exhausted")
      if (failed) this._reportProblem("gave_up", failed, { code })
      return
    }

    const next = streams[this._sourceIndex]
    console.log(`Stream failed, trying: ${next.label}`)
    // Before it plays, this is only a browser that can't play the format
    if (this._watched) this._reportProblem("failed", failed, { code })

    // Carry on from where the failed source stopped, playing only if it was
    const time = this.player.currentTime()
    const wasPlaying = !this.player.paused() || this.player.autoplay()

    this.player.error(null)
    this.player.off("seeking")
    this.player.src([{ src: next.url, type: next.mime_type }])
    this._attachSeekHandler(next)
    this._stallSource = next
    this._stallAttempts = 0
    if (time > 0) this.player.one("loadedmetadata", () => this.player.currentTime(time))
    if (wasPlaying) this.player.play()
  }

  _attachSeekHandler(source) {
    if (source.seek_mode === "timestamp") {
      this.player.on("seeking", () => this._handleLiveSeek(source.url))
    }
  }

  _handleLiveSeek(baseUrl) {
    const currentTime = this.player.currentTime()
    const buffered = this.player.buffered()
    for (let i = 0; i < buffered.length; i++) {
      if (currentTime >= buffered.start(i) && currentTime <= buffered.end(i)) return
    }
    this._startStreamAt(baseUrl, currentTime)
  }

  _startStreamAt(baseUrl, time) {
    const url = new URL(baseUrl, window.location.origin)
    url.searchParams.set("start", Math.floor(time).toString())
    this.player.src([{ src: url.toString(), type: "video/mp4" }])
    this.player.play()
  }

  _savePosition() {
    // Watching or looping a marker shouldn't lose your place in the film
    if (!this.player || !this._watched || !this.hasWatchUrlValue || this._loopId) return
    // A source that is only just loading, or being replaced, says 0
    const time = this._time()
    if (!time || this.player.seeking() || time === this._savedTime) return

    this._savedTime = time
    this.resumeValue = time // for when the source is reloaded
    fetch(this.watchUrlValue, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content,
      },
      body: JSON.stringify({ position: time }),
      keepalive: true, // finishes even if the page is closing
    }).catch((error) => {
      this._savedTime = null // so the next one tries again
      console.warn("Couldn't save the position", error)
    })
  }

  _hideMiniPlayer() {
    const mini = document.getElementById("mini-player")
    if (mini) mini.classList.add("hidden")
  }
}
