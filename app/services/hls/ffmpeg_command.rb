module Hls
  class FfmpegCommand
    # Build FFmpeg command for HLS transcode.
    # Single process per video — runs until killed or EOF.
    # Produces manifest.m3u8 + dotfile segments (.N.ts).
    def self.build(input:, output_dir:, config:, from_segment: 0)
      cmd = base_cmd
      cmd += input_opts(input)
      cmd += ["-ss", (from_segment * Hls::StreamManager::SEGMENT_DURATION).to_s] if from_segment > 0
      cmd += ["-i", input]
      cmd += audio_map(config[:audio_index])
      cmd += video_opts(config)
      cmd += audio_opts(config)

      # -copyts preserves the source PTS, and the MPEG-TS muxer adds a fixed ~1.48s
      # startup offset to *every* process regardless of seek. So a no-seek process
      # and a restart that seeks to segment N both place segment N at the same PTS
      # (N*2 + 1.48), making restarts seamless — segment N-1 ends exactly where the
      # restarted segment N begins. Do NOT re-zero the timeline (e.g. -output_ts_offset
      # or -avoid_negative_ts make_zero): that makes each restart jump back to ~0 and
      # tears a gap into the scrubber at every boundary.
      cmd += %w[-sn -copyts -avoid_negative_ts disabled]

      cmd += [
        "-f", "hls",
        "-start_number", from_segment.to_s,
        "-hls_time", Hls::StreamManager::SEGMENT_DURATION.to_s,
        "-hls_flags", "split_by_time",
        "-hls_segment_type", "mpegts",
        "-hls_playlist_type", "vod",
        "-hls_segment_filename", output_dir.join(".%d.ts").to_s,
        output_dir.join("manifest.m3u8").to_s
      ]

      cmd
    end

    def self.base_cmd
      %w[ffmpeg -hide_banner -loglevel error]
    end
    private_class_method :base_cmd

    # Remote (HTTP) sources — notably Opus-in-MKV — intermittently die during the
    # input-seek before writing a segment when FFmpeg's default probe is too small
    # to set the decoder up. Give remote inputs a larger probe window. Local files
    # probe off fast disk and don't need it. Tunable via ENV.
    def self.input_opts(input)
      return [] unless input.to_s.start_with?("http")
      analyze = ENV.fetch("CANISTER_HTTP_ANALYZEDURATION", "10000000") # 10s
      probe = ENV.fetch("CANISTER_HTTP_PROBESIZE", "50000000")         # 50MB cap
      ["-analyzeduration", analyze, "-probesize", probe]
    end

    # Picks an audio track by its number in the file. Without one, FFmpeg chooses.
    def self.audio_map(index)
      index ? ["-map", "0:V:0", "-map", "0:#{index}"] : []
    end

    def self.video_opts(config)
      VideoEncoder.video_opts(
        copy: config[:video_copy],
        force_keyframes: Hls::StreamManager::SEGMENT_DURATION
      )
    end
    private_class_method :video_opts

    def self.audio_opts(config)
      if config[:audio_transcode]
        %w[-c:a aac -ac 2]
      else
        %w[-c:a copy]
      end
    end
    private_class_method :audio_opts
  end
end
