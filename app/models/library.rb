class Library < ApplicationRecord
  broadcasts_refreshes

  has_many :videos, dependent: :destroy

  enum :kind, {local: "local", http: "http", webdav: "webdav", s3: "s3",
                jellyfin: "jellyfin", plex: "plex", dlna: "dlna"}, prefix: true
  enum :default_video_kind, {video: "video", music_video: "music_video"}

  # Persisted result of the last reachability probe. Probed lazily by the
  # backend with asymmetric backoff so a down server isn't hammered. See
  # Library::Backend#available?.
  enum :reachability, {unknown: "unknown", reachable: "reachable", unreachable: "unreachable"},
    prefix: :reachability

  validates :name, presence: true
  validates :path, presence: true, uniqueness: true

  # A new location/credentials invalidate the cached probe result.
  before_save :reset_reachability, if: :connection_details_changed?

  def backend
    @backend ||= case kind
    when "local" then Library::LocalBackend.new(self)
    when "webdav" then Library::WebdavBackend.new(self)
    when "http" then Library::HttpBackend.new(self)
    else
      Library::UnsupportedBackend.new(self)
    end
  end

  def backend_supported?
    backend.supported?
  end

  def scan
    ScanJob.perform_later(id)
  end

  def local?
    kind == "local"
  end

  def remote?
    !local?
  end

  # Display status derived from the *recorded* reachability — never probes, so
  # it's safe to call per row on the index. Returns [status, label].
  def reachability_summary
    return [:unsupported, "Unsupported"] unless backend_supported?
    return [:available, "Available"] if local? || reachability_reachable?
    return [:unreachable, "Unreachable"] if reachability_unreachable?

    [:unknown, "Not checked"]
  end

  private

  def connection_details_changed?
    will_save_change_to_path? || will_save_change_to_username? || will_save_change_to_password?
  end

  def reset_reachability
    self.reachability = "unknown"
    self.reachability_checked_at = nil
  end
end
