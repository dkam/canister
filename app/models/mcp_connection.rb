# An app that may use /mcp, such as Claude, for the user who approved it.
#
# Approving it gives the app a code, which it swaps for an access token and a refresh
# token (OAuth 2.1). The access token lasts an hour, and the refresh token gets the next
# pair. Only digests are kept. A connection lasts until it's removed under Settings.
#
# These are apart from Devices, so that neither's token works in place of the other's.
class McpConnection < ApplicationRecord
  CODE_LASTS = 5.minutes
  TOKEN_LASTS = 1.hour
  SEEN_EVERY = 5.minutes
  # How long a used refresh token still works, for an app that never got the answer
  RETRY_WITHIN = 1.minute

  Tokens = Data.define(:access, :refresh)

  belongs_to :user

  scope :connected, -> { where.not(token_digest: nil) }
  scope :lapsed, -> { where(token_digest: nil, created_at: ...CODE_LASTS.ago) }

  class << self
    # Returns the code for the app to collect its tokens with
    def approve(user:, client:, redirect_uri:, code_challenge:)
      lapsed.delete_all
      code = SecureRandom.hex(32)
      create!(user: user, client_id: client.id, name: client.name, redirect_uri: redirect_uri,
        code_challenge: code_challenge, code_digest: digest(code))
      code
    end

    # Both of these return Tokens, or nil if what they were given is no good
    def redeem(code, client_id:, redirect_uri:, code_verifier:)
      return if code.blank?

      connection = where(created_at: CODE_LASTS.ago..).find_by(code_digest: digest(code), client_id: client_id, redirect_uri: redirect_uri)
      return unless connection&.verified_by?(code_verifier)

      connection.issue({code_digest: digest(code)}, code_digest: nil, code_challenge: nil)
    end

    def refresh(token, client_id:)
      return if token.blank?

      used = digest(token)
      connection = find_by(refresh_digest: used, client_id: client_id)
      return connection.issue({refresh_digest: used}, previous_refresh_digest: used, refreshed_at: Time.current) if connection

      connection = find_by(previous_refresh_digest: used, client_id: client_id)
      return unless connection
      return connection.issue({previous_refresh_digest: used}) if connection.refreshed_at.after?(RETRY_WITHIN.ago)

      # Two parties have the same token, and there's no telling which is the app
      Rails.logger.warn "[mcp] removed #{connection.name} (#{connection.id}): an old refresh token was used again"
      connection.destroy!
      nil
    end

    def authenticate(token)
      where(token_expires_at: Time.current..).find_by(token_digest: digest(token)) if token.present?
    end

    def digest(value) = Digest::SHA256.hexdigest(value.to_s)
  end

  # Proof Key for Code Exchange, with S256
  def verified_by?(code_verifier)
    challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(code_verifier.to_s), padding: false)
    ActiveSupport::SecurityUtils.secure_compare(challenge, code_challenge.to_s)
  end

  # Replaces the tokens, if what they're asked for with hasn't been used in the meantime
  def issue(given, **changes)
    tokens = Tokens.new(access: SecureRandom.hex(32), refresh: SecureRandom.hex(32))
    issued = self.class.where(id: id, **given).update_all(
      token_digest: self.class.digest(tokens.access), token_expires_at: TOKEN_LASTS.from_now,
      refresh_digest: self.class.digest(tokens.refresh), last_seen_at: Time.current, updated_at: Time.current, **changes
    )
    tokens if issued == 1
  end

  def seen
    touch(:last_seen_at) if last_seen_at.nil? || last_seen_at < SEEN_EVERY.ago
  end

  def label = name
end
