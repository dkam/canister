# Runs ffmpeg, and says why if it fails
module FfmpegCommand
  class Error < StandardError; end

  # A damaged file can fill the output. The reason it stopped is at the end.
  OUTPUT_LIMIT = 1000

  # timeout: how many seconds it may take
  # hide: an input whose address may hold a password, and what to show in its place
  def self.run(*arguments, failure:, hide: {}, timeout: nil)
    output, status = capture(["ffmpeg", "-v", "error", "-nostdin", "-y", *arguments], timeout)
    return if status.success?

    # Before cutting it short, which could leave half an address
    hide.each { |address, name| output = output.gsub(address, name) }
    reason = output.scrub.strip.last(OUTPUT_LIMIT).presence || "ffmpeg said nothing"
    ended = status.signaled? ? "signal #{status.termsig}" : "exit #{status.exitstatus}"
    ended = "stopped after #{timeout.round}s" if timeout && status.termsig == Signal.list["KILL"]
    raise Error, "#{failure} (#{ended}): #{reason}"
  end

  def self.capture(command, timeout)
    Open3.popen2e(*command) do |input, output, process|
      input.close
      reader = Thread.new { output.read }
      Process.kill(:KILL, process.pid) unless process.join(timeout)
      [reader.value, process.value]
    end
  end
  private_class_method :capture
end
