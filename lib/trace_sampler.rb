# Chooses which requests and jobs are timed for Splat: every page and most jobs, a
# few of whatever comes in floods, and none of the video streams, which would bury
# the rest. Splat scales what it counts by the share that was sent.
module TraceSampler
  # Of requests and jobs that come by the hundred, time this share
  FEW = 0.05

  # Polling, sockets, and streams that last as long as somebody watches
  NEVER = %r{\A/(?:
    up | cable | jobs/status | settings/activity |
    videos/[^/]+/stream(?:_.+)? |
    s/[^/]+/(?:video\.mp4 | download) |
    jellyfin/(?:Videos/[^/]+/(?:stream.* | converted\.mp4) | Items/[^/]+/Download | System/Ping | QuickConnect/Connect | socket)
  )/?\z}xi

  # Pictures, clips, the search box while someone types, and the player saving its place
  # every ten seconds
  FLOODS = %r{\A/(?:
    search |
    videos/[^/]+/(?:screenshot|preview|webp|sprite|vtt|watch)\b.* |
    images/[^/]+/(?:file|thumbnail) |
    galleries/[^/]+/.+ |
    s/[^/]+/(?:picture\.jpg | preview\.mp4 | play) |
    rails/active_storage/.+ |
    jellyfin/(?:Items/[^/]+/Images/.+ | Sessions/Playing/Progress)
  )/?\z}xi

  # A scan queues several of these for each file. The rest run every few minutes,
  # or whenever a record changes.
  FLOOD_JOBS = %w[
    ProbeVideoJob DetectHlsCopySafeJob GenerateScreenshotJob GeneratePreviewJob GenerateSpriteJob
    GenerateThumbnailJob GenerateMarkerClipJob MatchMovieJob FetchMoviePicturesJob MatchShowJob FetchShowPicturesJob
    RetryDeadJobsJob ResumePausedJobsJob SolidQueue::RecurringJob
  ].freeze
  FLOOD_JOB_LIBRARIES = %w[Turbo:: ActiveStorage::].freeze

  # For Sentry's traces_sampler. What the caller decided is ignored, so a header
  # on a request can't turn timing on. share scales everything, from 0 to 1.
  def self.rate(context, share:)
    name = context.dig(:transaction_context, :name).to_s

    case context.dig(:transaction_context, :op)
    when "http.server" then share * request_rate(name)
    when "queue.process" then share * job_rate(name)
    else 0.0
    end
  end

  def self.request_rate(path)
    case path
    when NEVER then 0.0
    when FLOODS then FEW
    else 1.0
    end
  end

  def self.job_rate(name)
    (FLOOD_JOBS.include?(name) || name.start_with?(*FLOOD_JOB_LIBRARIES)) ? FEW : 1.0
  end
end
