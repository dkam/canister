# An app that uses Canister through the Jellyfin API, such as Rivulet on an Apple TV
# or Streamyfin on a phone.
#
# It asks to connect and shows a code. Someone who is signed in types the code into
# Canister, which makes the device theirs, and the app then collects its token. Only
# digests of the secret and the token are kept, so neither can be read back out.
#
# A device stays connected until it's removed, unlike a browser's Session.
class Device < ApplicationRecord
  CODE_LASTS = 10.minutes
  # Players report every few seconds, and this only needs to be roughly right
  SEEN_EVERY = 5.minutes

  belongs_to :user, optional: true

  scope :connected, -> { where.not(token_digest: nil) }
  scope :connecting, -> { where(token_digest: nil, created_at: CODE_LASTS.ago..) }
  scope :lapsed, -> { where(token_digest: nil, created_at: ...CODE_LASTS.ago) }

  # The secret, and the token below, are only known to whoever asked for them
  attr_reader :secret

  class << self
    # An app that wants to connect
    def ask(name:, app:)
      lapsed.delete_all
      device = new(name: name, app: app)
      device.start_waiting
      device
    end

    # The device that is waiting with this secret, approved or not
    def waiting_with(secret)
      connecting.find_by(secret_digest: digest(secret)) if secret.present?
    end

    # Someone typed the code. Returns nil if no app is showing it.
    def approve(code, user:)
      device = connecting.where(user_id: nil).find_by(code: code.to_s.gsub(/\D/, "").presence)
      device&.update!(user: user, code: nil)
      device
    end

    def authenticate(token)
      connected.find_by(token_digest: digest(token)) if token.present?
    end

    def digest(value) = Digest::SHA256.hexdigest(value.to_s)
  end

  def approved? = user_id.present?

  # Gives the app its token, once. The secret stops working.
  def connect!
    token = SecureRandom.hex(32)
    update!(token_digest: self.class.digest(token), secret_digest: nil, code: nil, last_seen_at: Time.current)
    token
  end

  def seen
    touch(:last_seen_at) if last_seen_at.nil? || last_seen_at < SEEN_EVERY.ago
  end

  def label = [app, name].compact_blank.join(" on ").presence || "An app"

  def start_waiting
    @secret = SecureRandom.hex(32)
    self.secret_digest = self.class.digest(@secret)
    begin
      self.code = format("%06d", SecureRandom.random_number(1_000_000))
      save!
    rescue ActiveRecord::RecordNotUnique
      retry
    end
  end
end
