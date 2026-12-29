# Runs ffmpeg, and says why if it fails
module FfmpegCommand
  class Error < StandardError; end

  # A damaged file can fill the output. The reason it stopped is at the end.
  OUTPUT_LIMIT = 1000

  # hide: an input whose address may hold a password, and what to show in its place
  def self.run(*arguments, failure:, hide: {})
    output, status = Open3.capture2e("ffmpeg", "-v", "error", "-nostdin", "-y", *arguments)
    return if status.success?

    # Before cutting it short, which could leave half an address
    hide.each { |address, name| output = output.gsub(address, name) }
    reason = output.scrub.strip.last(OUTPUT_LIMIT).presence || "ffmpeg said nothing"
    ended = status.signaled? ? "signal #{status.termsig}" : "exit #{status.exitstatus}"
    raise Error, "#{failure} (#{ended}): #{reason}"
  end
end
