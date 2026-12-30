# App-wide settings, kept in a single row. Read them with Setting.current, which
# has the defaults until something is saved.
class Setting < ApplicationRecord
  DISCOVERY_SUFFIX = %r{/\.well-known/openid-configuration/?\z}

  normalizes :visage_url, with: ->(url) { url.strip.chomp("/").presence }
  # People often paste the discovery address. A trailing slash can be part of the
  # issuer's name, so it stays.
  normalizes :oidc_issuer, with: ->(url) { url.strip.sub(DISCOVERY_SUFFIX, "").presence }
  normalizes :oidc_client_id, :oidc_client_secret, :tmdb_key, with: ->(value) { value.strip.presence }

  validate { must_be_http(:visage_url, "The address") }
  validate { must_be_http(:oidc_issuer, "The issuer") }

  def self.current = first || new

  def visage_server = visage_url || Faces::VisageClient::CLOUD_URL

  def visage_cloud? = visage_url.nil?

  # Where films' details come from, or nil until there's a key
  def tmdb = (Tmdb::Client.new(tmdb_key) if tmdb_key)

  # Saves a key once TMDB has accepted it
  def update_tmdb_key(key)
    self.tmdb_key = key
    if tmdb_key.nil?
      errors.add(:tmdb_key, "Enter your key.")
      return false
    end

    tmdb.check
    save
  rescue Tmdb::Error => e
    errors.add(:tmdb_key, e.message)
    false
  end

  # The OpenID Connect provider people sign in with, or nil before setup
  def oidc_provider
    return unless oidc_issuer && oidc_client_id

    Oidc::Provider.new(issuer: oidc_issuer, client_id: oidc_client_id, client_secret: oidc_client_secret)
  end

  # Saves the provider's details if there is a provider at that address. A blank
  # secret keeps the one saved for the same client, since the form never shows it.
  def update_oidc(attributes)
    kept_secret = oidc_client_secret
    assign_attributes(attributes)
    self.oidc_client_secret ||= kept_secret unless oidc_client_id_changed?

    errors.clear
    errors.add(:oidc_client_id, "Enter the client ID.") if oidc_client_id.nil?
    errors.add(:oidc_issuer, "Enter the issuer.") if oidc_issuer.nil?
    must_be_http(:oidc_issuer, "The issuer")
    return false if errors.any?

    self.oidc_issuer = oidc_provider.confirmed_issuer
    save
  rescue Oidc::Provider::Error => e
    errors.add(:oidc_issuer, e.message)
    false
  end

  private

  def must_be_http(attribute, name)
    url = self[attribute]
    return if url.nil?

    uri = URI.parse(url)
    errors.add(attribute, "#{name} must start with http:// or https://") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(attribute, "#{name} isn't a valid address")
  end
end
