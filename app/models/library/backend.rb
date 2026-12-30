class Library::Backend
  attr_reader :library

  def initialize(library)
    @library = library
  end

  def list_files(extensions:)
    raise NotImplementedError
  end

  def file_exists?(relative_path)
    raise NotImplementedError
  end

  # :present, :missing or :unknown (storage unreachable or gave no clear answer).
  # Anything destructive must act only on :missing.
  def file_status(relative_path)
    raise NotImplementedError
  end

  # Whether the library's root can be read right now and holds something. An
  # empty root doesn't count, because that is what an unmounted volume looks
  # like. Uncached and stricter than #available?: check it before deleting.
  def populated?
    raise NotImplementedError
  end

  def ffmpeg_input(relative_path)
    raise NotImplementedError
  end

  def file_size(relative_path)
    raise NotImplementedError
  end

  def read_range(relative_path, range)
    raise NotImplementedError
  end

  # Yields the bytes of an inclusive Range in chunks, without loading it whole.
  def stream_range(relative_path, range)
    raise NotImplementedError
  end

  # Something that changes when the file does, such as an ETag. Nil if it isn't known.
  def file_version(relative_path)
    nil
  end

  # Whether files here may be copied to another library. Override it for a server that
  # can refuse downloads. Pages ask while they render, so it mustn't make a request.
  def copyable?
    true
  end

  # A URL the browser can fetch the file from by itself, such as a signed bucket
  # URL. nil means Canister has to relay the bytes.
  def direct_url(relative_path)
    nil
  end

  # The server's own id for a file, for kinds of library that have one
  def external_id(relative_path)
    nil
  end

  # What's already known about a file from the last listing, as a new item's attributes
  def details(relative_path)
    {}
  end

  # An episode's show is described by what a new Show would start with, and which
  # pictures there are to fetch. show_id is what its source calls it. See ShowSource.
  Episode = Data.define(:show_id, :show, :season_number, :number, :last_number, :title, :former_title)

  # What a file says about the episode it is. Nil for anything else.
  def episode(relative_path)
    EpisodeName.parse(relative_path, library_name: library.name)
  end

  # What kind of video the server says it is, as one of Video.kinds. Nil if it doesn't say.
  def video_kind(relative_path)
    nil
  end

  # A JPEG to stand for the video, if the server has one. Otherwise a frame is used.
  def picture(relative_path)
    nil
  end

  # Whether to make preview clips. Seek-bar previews are Library#seek_previews.
  def generates_previews?
    true
  end

  def absolute_path(relative_path)
    raise NotImplementedError
  end

  def local?
    false
  end

  def remote?
    !local?
  end

  # Whether this kind has a working backend implementation. Unsupported
  # kinds (plex, dlna, unknown) override this to false.
  def supported?
    true
  end

  # Coarse health of the backend, for UI messaging.
  # :unsupported — no implementation for this kind
  # :unreachable — implemented but the server isn't answering
  # :available   — implemented and reachable
  def status
    return :unsupported unless supported?

    available? ? :available : :unreachable
  end

  def status_label
    case status
    when :unsupported then "Unsupported backend"
    when :unreachable then "Unreachable"
    else "Available"
    end
  end

  # How long a probe result is trusted before we probe again. Asymmetric:
  # a reachable backend is re-checked often so it stays fresh, while an
  # unreachable one is backed off so a dead server is hit at most once per
  # window instead of paying the connect timeout on every request.
  REACHABLE_TTL = 30        # seconds
  UNREACHABLE_TTL = 5 * 60  # seconds

  # Cheap, persisted liveness check. Local backends are always available.
  # Remote backends probe the server and record the result on the library,
  # so the status survives restarts and is visible in the UI.
  def available?
    return true if local?
    return probe unless library.persisted? # nothing to cache on an unsaved record

    refresh_reachability! unless reachability_fresh?
    library.reachability_reachable?
  end

  # Why none of the library's files can be read right now, as one of
  # Library.jobs_paused_reasons. Nil if they can, or if nobody could ever read them.
  # fresh: ask the server, even if it answered a moment ago.
  def outage(fresh: false)
    return unless supported?

    refresh_reachability! if fresh && library.persisted?
    :not_answering unless available?
  end

  # Subclasses override to perform an actual reachability probe.
  # Must return true (reachable) or false (unreachable), never raise.
  def probe
    true
  end

  private

  def reachability_fresh?
    checked = library.reachability_checked_at
    return false if checked.nil?

    ttl = library.reachability_unreachable? ? UNREACHABLE_TTL : REACHABLE_TTL
    checked > ttl.seconds.ago
  end

  def refresh_reachability!
    library.update_columns(
      reachability: probe ? "reachable" : "unreachable",
      reachability_checked_at: Time.current
    )
  end
end
