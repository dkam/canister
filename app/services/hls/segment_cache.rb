module Hls
  class SegmentCache
    KEEP_FIRST_SEGMENTS = 15
    MAX_CACHE_SIZE = (ENV.fetch("HLS_MAX_CACHE_SIZE_GB", "5").to_f * 1024 * 1024 * 1024).to_i

    # What the segments of a video are kept under. Each audio track has its own, because
    # the sound is in them.
    def self.key(video_id, audio_index = nil) = [video_id, audio_index].compact.join("-a")

    # Every folder that holds segments of a video
    def self.dirs_of(video_id)
      hls_root = Rails.root.join("tmp", "hls")
      [hls_root.join(video_id.to_s), *hls_root.glob("#{video_id}-a*")].select(&:exist?)
    end

    def initialize
      @lru = {} # key => Time (Ruby Hash preserves insertion order)
      populate_lru
    end

    def hls_dir(key)
      Rails.root.join("tmp", "hls", key.to_s)
    end

    def segment_exists?(key, segment_idx)
      hls_dir(key).join("#{segment_idx}.ts").exist?
    end

    def touch(key)
      @lru.delete(key)
      @lru[key] = Time.now
    end

    def ensure_dir(key)
      dir = hls_dir(key)
      FileUtils.mkdir_p(dir)
      dir
    end

    # Evict LRU videos until under MAX_CACHE_SIZE.
    # skip_keys: set of the keys with active primary processes.
    def evict_if_needed(skip_keys: Set.new)
      hls_root = Rails.root.join("tmp", "hls")
      return unless hls_root.exist?

      total_size = dir_size(hls_root)
      return if total_size <= MAX_CACHE_SIZE

      @lru.each do |key, _|
        break if total_size <= MAX_CACHE_SIZE
        next if skip_keys.include?(key)

        dir = hls_dir(key)
        if dir.exist?
          freed = evict_video(dir)
          total_size -= freed
          Rails.logger.info "HLS SegmentCache: evicted #{key} (#{(freed / 1024.0 / 1024).round(1)} MB freed)"
        end

        unless dir.exist?
          @lru.delete(key)
        end
      end
    end

    private

    def populate_lru
      hls_root = Rails.root.join("tmp", "hls")
      return unless hls_root.exist?

      Dir.children(hls_root)
        .map { |d| [d, hls_root.join(d)] }
        .select { |_, p| File.directory?(p) }
        .sort_by { |_, p| File.mtime(p) }
        .each { |id, _| @lru[id] = Time.now }
    end

    def evict_video(dir)
      freed = 0
      segments = Dir[File.join(dir, "*.ts")]

      keep = []
      remove = []
      segments.each do |f|
        n = File.basename(f)[/\A(\d+)\.ts\z/, 1]&.to_i
        if n && n < KEEP_FIRST_SEGMENTS
          keep << f
        else
          remove << f
        end
      end

      remove.each do |f|
        freed += File.size(f) rescue 0
        File.delete(f) rescue nil
      end

      %w[manifest.m3u8 ffmpeg.log].each do |name|
        path = File.join(dir, name)
        if File.exist?(path)
          freed += File.size(path) rescue 0
          File.delete(path) rescue nil
        end
      end

      FileUtils.rm_rf(dir) if keep.empty?

      freed
    end

    def dir_size(path)
      Dir.glob(File.join(path, "**", "*"))
        .select { |f| File.file?(f) }
        .sum { |f| File.size(f) }
    rescue Errno::ENOENT
      0
    end
  end
end
