# Takes the secrets out of what's sent to Splat: the messages of errors, and the
# queries and addresses in timings. A library's address can hold
# a password, and a signed S3 address opens the file, and a Jellyfin
# server's token signs in to it. They all turn up in the
# messages of network and FFmpeg errors. SafeText does more, for what Claude sees.
module ErrorScrubber
  PASSWORD = %r{(?<=://)[^/\s"'<>]+@}
  SIGNATURE = /(?<=[?&]|&amp;)(X-Amz-(?:Signature|Credential|Security-Token))=[^&\s"'<>]+/i

  JELLYFIN_TOKEN = /(?<=[?&]|&amp;)(ApiKey|api_key)=[^&\s"'<>]+/i

  # A shared video's address opens it for anyone
  SHARED_LINK = %r{(?<=/s/)[A-Za-z0-9]{32}}

  # In an Authorization header: Jellyfin's Token="…", or Basic and Bearer
  HEADER = /\b(Token=")[^"]+|\b((?:Basic|Bearer) )[\w\-.~+\/=]{15,}/i

  # For Sentry's before_send
  def self.call(event)
    event.message = scrub(event.message) if event.message
    event.exception&.values&.each { |error| error.value = scrub(error.value) }
    scrub_request(event)
    event
  end

  # A quoted value in SQL, such as the words of a search
  SQL_VALUE = /'(?:[^']|'')*'/

  # Making a signed link to a stored file. The link itself is in the span.
  SIGNED_LINK = "file.service_url.active_storage"

  # For Sentry's before_send_transaction. Splat would count the breadcrumbs as the
  # page's queries, but only the last 100 are kept, so leave it the spans.
  def self.transaction(event)
    event.breadcrumbs = nil
    scrub_request(event)
    event.contexts = scrub_all(event.contexts)
    event.spans = event.spans.reject { |span| span[:op] == SIGNED_LINK }.map do |span|
      span = span.merge(description: span[:description].gsub(SQL_VALUE, "?")) if span[:op].to_s.start_with?("db.") && span[:description]
      scrub_all(span)
    end
    event
  end

  def self.scrub_request(event)
    event.request.url = scrub(event.request.url) if event.request&.url
  end

  def self.scrub_all(value)
    case value
    when Hash then value.transform_values { |item| scrub_all(item) }
    when Array then value.map { |item| scrub_all(item) }
    when String then scrub(value)
    else value
    end
  end

  def self.scrub(text)
    text.to_s.scrub.gsub(PASSWORD, "[FILTERED]@").gsub(SIGNATURE, '\1=[FILTERED]').gsub(JELLYFIN_TOKEN, '\1=[FILTERED]')
      .gsub(SHARED_LINK, "[FILTERED]").gsub(HEADER, '\1\2[FILTERED]')
  end
end
