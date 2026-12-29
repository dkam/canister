# Takes the secrets out of an error report's messages. A library's address can hold
# a password, and a signed S3 address opens the file, and both turn up in the
# messages of network and FFmpeg errors.
module ErrorScrubber
  PASSWORD = %r{(?<=://)[^/\s"'<>]+@}
  SIGNATURE = /(?<=[?&]|&amp;)(X-Amz-(?:Signature|Credential|Security-Token))=[^&\s"'<>]+/i

  # For Sentry's before_send
  def self.call(event)
    event.message = scrub(event.message) if event.message
    event.exception&.values&.each { |error| error.value = scrub(error.value) }
    event
  end

  def self.scrub(text)
    text.to_s.scrub.gsub(PASSWORD, "[FILTERED]@").gsub(SIGNATURE, '\1=[FILTERED]')
  end
end
