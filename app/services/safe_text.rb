# Makes values fit to show to Claude, or to keep in an ErrorReport: no secrets, no hidden
# characters, and not too long. File names, titles and error messages can come from other
# people's servers.
#
# ErrorScrubber knows what a secret looks like in an address. This also takes out the ones
# that Canister has stored, wherever they turn up.
class SafeText
  LIMIT = 500
  # Anything shorter would blank out ordinary words
  SHORTEST_SECRET = 6

  # Strings anywhere in a hash or an array
  def clean(value, limit: LIMIT)
    case value
    when Hash then value.to_h { |key, inner| [key, clean(inner, limit: limit)] }
    when Array then value.map { |inner| clean(inner, limit: limit) }
    when String, Symbol then text(value.to_s, limit)
    when Time, Date then value.iso8601
    when BigDecimal then value.to_f
    else value
    end
  end

  private

  def text(string, limit)
    string = ErrorScrubber.scrub(string)
    string = string.gsub(secrets, "[FILTERED]") if secrets
    # Newlines and tabs stay. The rest can hide text or change its order.
    string.gsub(/[[:cntrl:]&&[^\n\t]]|\p{Cf}/, "").truncate(limit)
  end

  def secrets
    return @secrets if defined?(@secrets)

    known = stored.compact.select { |secret| secret.length >= SHORTEST_SECRET }
    known = known.flat_map { |secret| [secret, ERB::Util.url_encode(secret), CGI.escape(secret)] }.uniq
    @secrets = known.any? ? Regexp.union(known.sort_by { |secret| -secret.length }) : nil
  end

  def stored
    [
      Rails.application.secret_key_base,
      ENV["SENTRY_DSN"],
      (Setup.code if Setup.open?),
      *Setting.pluck(:oidc_client_secret, :tmdb_key).flatten,
      *JellyfinServer.pluck(:access_token),
      *Share.pluck(:token),
      *Library.pluck(:password),
      # An S3 library's is its access key
      *Library.kind_s3.pluck(:username)
    ]
  end
end
