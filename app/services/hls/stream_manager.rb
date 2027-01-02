require "singleton"

module Hls
  class StreamManager
    include Singleton

    # Returned, not raised, when FFmpeg dies without producing the requested segment.
    # message carries the tail of ffmpeg.log so the cause is visible.
    TranscodeFailure = Class.new(StandardError)

    SEGMENT_DURATION = 2       # seconds per segment
    SEGMENT_WAIT_TIMEOUT = 15  # max seconds to wait for segment file
    MAX_SEGMENT_GAP = 5        # kill process if request > this many segments ahead
    MAX_SEGMENT_BUFFER = 15    # stop transcode when this many segments buffered ahead
    MONITOR_INTERVAL = 0.2     # background check frequency (seconds)
    MAX_IDLE_TIME = 30         # seconds before idle transcode is stopped
    SEGMENT_RETRY_LIMIT = 2    # restart attempts when ffmpeg dies before producing a segment

    attr_reader :cache

    def initialize
      @mutex = Mutex.new
      @cv = ConditionVariable.new
      @streams = {} # SegmentCache.key => TranscodeProcess
      @cache = SegmentCache.new
      @monitor_thread = nil
      @shutting_down = false
    end

    def segment_path(video, segment_idx, config)
      @cache.hls_dir(key_for(video, config)).join("#{segment_idx}.ts")
    end

    # Called from stream_hls_segment — returns :ok or :not_found.
    def request_segment(video, segment_idx, config)
      key = key_for(video, config)
      segment_path = segment_path(video, segment_idx, config)

      # Fast path: segment already on disk
      if segment_path.exist?
        @mutex.synchronize do
          tp = @streams[key]
          tp&.touch(segment_idx)
          @cache.touch(key)
        end
        log_seg(video, segment_idx, "cache_hit")
        return :ok
      end

      # Pre-flight: never spawn FFmpeg against a backend we know is down.
      # Checked outside the mutex (cached, but may probe) so a slow probe
      # can't block other videos' streams.
      unless video.backend_available?
        log_seg(video, segment_idx, "backend_unavailable")
        return TranscodeFailure.new("Library backend unavailable: #{video.library&.path}")
      end

      @mutex.synchronize do
        @cache.touch(key)

        # Restarting an FFmpeg with `-ss` input-seeks the source; for some inputs
        # (notably Opus-in-MKV over HTTP) that intermittently dies with a decode
        # error before writing the segment. Stash survives the same failures by
        # retrying, so do the same here rather than surfacing a fatal 502 that
        # collapses the player to its MP4 fallback.
        attempt = 0
        loop do
          tp = @streams[key]

          if tp.nil? || !tp.running?
            tp = ensure_transcode(key)
            log_seg(video, segment_idx, "start", attempt: attempt, from: segment_idx)
            tp.start(video, config, segment_idx, @cache.ensure_dir(key))
            ensure_monitor_running
          elsif needs_restart?(tp, segment_idx)
            log_seg(video, segment_idx, "restart", highest: tp.highest_generated)
            tp.stop
            tp.start(video, config, segment_idx, @cache.ensure_dir(key))
          else
            log_seg(video, segment_idx, "wait", highest: tp.highest_generated)
            tp.touch(segment_idx)
          end

          # Wait for the segment to appear on disk, or for FFmpeg to die trying.
          deadline = Time.now + SEGMENT_WAIT_TIMEOUT
          loop do
            break if segment_path.exist? || @shutting_down
            break unless tp.running? # FFmpeg exited — stop waiting, don't burn the full timeout
            remaining = deadline - Time.now
            break if remaining <= 0
            @cv.wait(@mutex, remaining)
          end

          if segment_path.exist?
            log_seg(video, segment_idx, "ok", attempt: attempt)
            return :ok
          end

          return :not_found if @shutting_down

          if tp.running?
            log_seg(video, segment_idx, "timeout", highest: tp.highest_generated)
            return :timeout # still encoding, just hasn't reached this segment yet
          end

          # FFmpeg exited without producing the segment. Retry the restart a
          # bounded number of times before giving up.
          error = tp.error_log
          attempt += 1
          log_seg(video, segment_idx, "ffmpeg_died", attempt: attempt, error: error)
          next if attempt <= SEGMENT_RETRY_LIMIT

          return error.present? ? TranscodeFailure.new(error) : :not_found
        end
      end
    end

    def shutdown
      @mutex.synchronize do
        @shutting_down = true
        @streams.each_value(&:stop)
        @cv.broadcast
      end
      @monitor_thread&.join(10)
    end

    private

    def key_for(video, config) = SegmentCache.key(video.id, config[:audio_index])

    # One structured line per segment decision so a playthrough can be traced
    # end-to-end: cache_hit → start/restart/wait → ok/timeout/ffmpeg_died.
    def log_seg(video, segment_idx, event, **fields)
      parts = fields.filter_map do |k, v|
        next if v.nil?
        v = v.to_s.gsub(/\s+/, " ").strip[0, 200] if k == :error
        "#{k}=#{v}"
      end
      Rails.logger.info(["[HLS]", "video=#{video.id}", "seg=#{segment_idx}", event, *parts].join(" "))
    end

    def ensure_transcode(key)
      @streams[key] ||= TranscodeProcess.new
    end

    def needs_restart?(tp, segment_idx)
      highest = tp.highest_generated
      return false if highest == -1 # Just started, give it time

      # Segment is behind what we've already generated — need to seek back
      return true if segment_idx <= highest

      # Segment is too far ahead — kill and restart closer
      gap = segment_idx - highest
      gap > MAX_SEGMENT_GAP
    end

    def ensure_monitor_running
      return if @monitor_thread&.alive?

      @monitor_thread = Thread.new do
        monitor_loop
      rescue => e
        Rails.logger.error "HLS StreamManager monitor error: #{e.class} - #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
        Rails.error.report(e, handled: false)
      end
    end

    def monitor_loop
      until @shutting_down
        broadcast = false

        @mutex.synchronize do
          @streams.each do |key, tp|
            next unless tp.stream

            # Monitor tick: rename dotfiles, detect exit
            broadcast = true if tp.monitor_tick

            # Buffer limit: stop transcode if enough segments buffered ahead
            if tp.running? && buffer_full?(tp)
              Rails.logger.debug "HLS StreamManager: buffer full for #{key}, pausing transcode"
              tp.stop
            end

            # Idle cleanup: stop transcode if no activity
            if tp.running? && tp.idle_seconds > MAX_IDLE_TIME
              Rails.logger.info "HLS StreamManager: idle timeout for #{key}"
              tp.stop
            end
          end

          @cv.broadcast if broadcast

          # Evict cache (skip videos with active transcodes)
          active_keys = @streams.select { |_, tp| tp.running? }.keys.to_set
          @cache.evict_if_needed(skip_keys: active_keys)
        end

        sleep MONITOR_INTERVAL
      end
    end

    # Check if MAX_SEGMENT_BUFFER segments ahead of the last requested segment exist on disk.
    # This matches Stash's checkTranscode: stop encoding when we're far enough ahead of playback.
    def buffer_full?(tp)
      return false unless tp.stream

      last_requested = tp.last_requested_segment
      dir = tp.stream.output_dir
      (last_requested..last_requested + MAX_SEGMENT_BUFFER).all? { |i| dir.join("#{i}.ts").exist? }
    end
  end
end
