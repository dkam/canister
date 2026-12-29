# Takes the secrets out of an error report's messages. A library's address can hold
# a password, and a signed S3 address opens the file, and a Jellyfin
# server's token signs in to it. They all turn up in the
# messages of network and FFmpeg errors. SafeText does more, for what Claude sees.
module ErrorScrubber
  PASSWORD = %r{(?<=://)[^/\s"'<>]+@}
  SIGNATURE = /(?<=[?&]|&amp;)(X-Amz-(?:Signature|Credential|Security-Token))=[^&\s"'<>]+/i

  JELLYFIN_TOKEN = /(?<=[?&]|&amp;)(ApiKey|api_key)=[^&\s"'<>]+/i

  # In an Authorization header: Jellyfin's Token="…", or Basic and Bearer
  HEADER = /\b(Token=")[^"]+|\b((?:Basic|Bearer) )[\w\-.~+\/=]{15,}/i

  # For Sentry's before_send
  def self.call(event)
    event.message = scrub(event.message) if event.message
    event.exception&.values&.each { |error| error.value = scrub(error.value) }
    event
  end

  def self.scrub(text)
    text.to_s.scrub.gsub(PASSWORD, "[FILTERED]@").gsub(SIGNATURE, '\1=[FILTERED]').gsub(JELLYFIN_TOKEN, '\1=[FILTERED]')
      .gsub(HEADER, '\1\2[FILTERED]')
  end
end
