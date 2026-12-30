class GeneratePreviewService
  CHUNK_COUNT = 12
  CHUNK_DURATION = 0.75
  WIDTH = 640
  # In all. Cutting takes seconds, unless the film is damaged or has no index, when each
  # part can mean reading gigabytes to find it.
  SECONDS_ALLOWED = 5 * 60

  def initialize(video:)
    @video = video
  end

  def start
    return if @video.preview_clip.attached? || !@video.generates_previews?

    Rails.logger.info("Generating preview for #{@video.path}")

    movie = FFMPEG::Movie.new(@video.ffmpeg_input)

    Dir.mktmpdir("canister_preview") do |tmpdir|
      chunk_paths = generate_chunks(movie, tmpdir)
      concat_path = write_concat_file(tmpdir, chunk_paths)
      output_path = File.join(tmpdir, "preview.mp4")

      concatenate_chunks(concat_path, output_path)

      @video.preview_clip.attach(
        io: File.open(output_path),
        filename: "preview_#{@video.id}.mp4",
        content_type: "video/mp4"
      )

      Rails.logger.info("Created preview for #{@video.path}")
    end

    @video
  end

  private

  # The ones that could be cut. A file can be damaged in places, or have sound that goes
  # on after its picture.
  def generate_chunks(movie, tmpdir)
    step = movie.duration / CHUNK_COUNT
    failure = nil
    deadline = now + SECONDS_ALLOWED
    chunk_paths = CHUNK_COUNT.times.filter_map do |i|
      chunk_path = File.join(tmpdir, "chunk_#{i.to_s.rjust(3, "0")}.mp4")
      cut_chunk(chunk_path, i * step, timeout: [deadline - now, 0].max)
      chunk_path
    rescue VideoCutter::Error => e
      # Or the preview would be kept without the parts that couldn't be read just now
      @video.check_library_reachable
      failure = e
      nil
    end
    raise failure if chunk_paths.empty? || (now >= deadline && chunk_paths.size < CHUNK_COUNT / 2)

    Rails.logger.warn("Preview for #{@video.path} is missing a part: #{failure.message}") if failure
    chunk_paths
  end

  # yuv420p, because browsers can't play the 10-bit video that a 10-bit film would give,
  # and libx264 refuses to make it with this profile
  def cut_chunk(path, from, timeout:)
    VideoCutter.cut(@video, to: path, from: from, length: CHUNK_DURATION, timeout: timeout,
      options: %W[-abort_on empty_output -c:v libx264 -pix_fmt yuv420p -profile:v high -level 4.2
        -preset medium -crf 21 -fps_mode vfr -threads 4 -vf scale=#{WIDTH}:-2 -an])
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def write_concat_file(tmpdir, chunk_paths)
    concat_path = File.join(tmpdir, "files.txt")
    File.write(concat_path, chunk_paths.map { |p| "file '#{p}'" }.join("\n"))
    concat_path
  end

  def concatenate_chunks(concat_path, output_path)
    FfmpegCommand.run("-f", "concat", "-safe", "0", "-i", concat_path, "-c", "copy", output_path,
      failure: "Couldn't join the parts of the preview of #{@video.path}")
  end
end
