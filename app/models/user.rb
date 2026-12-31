# Someone who may use Canister, and do everything in it. Either the OpenID Connect
# provider let them in, or they claimed Canister with a username and password.
class User < ApplicationRecord
  has_many :sessions, dependent: :destroy
  has_many :watches, dependent: :delete_all
  has_many :transfers, dependent: :delete_all
  has_many :devices, dependent: :destroy
  has_many :mcp_connections, dependent: :destroy
  has_secure_password validations: false

  normalizes :username, with: ->(name) { name.strip.downcase }

  scope :with_password, -> { where.not(password_digest: nil) }

  with_options unless: :issuer do
    validates :username, presence: true
    validates :password, presence: true, length: {minimum: 8}, on: :create
  end
  # As much as bcrypt reads
  validates :password, length: {maximum: 72, too_long: "is too long"}, allow_nil: true
  validates :password, confirmation: true

  # The subject names the same person for good. A name or an email can change.
  def self.from_claims(claims)
    user = find_or_initialize_by(issuer: claims["iss"], subject: claims["sub"])
    user.update_from(claims)
    user
  end

  # Lets this user sign in as the person in the claims. If that person has signed in
  # before, both are the same person, so the other user is merged into this one.
  def link(claims)
    transaction do
      other = User.where.not(id: id).find_by(issuer: claims["iss"], subject: claims["sub"])
      if other
        other.sessions.update_all(user_id: id)
        other.devices.update_all(user_id: id)
        other.mcp_connections.update_all(user_id: id)
        other.transfers.update_all(user_id: id)
        take_watches_from(other)
        other.reload.destroy!
      end
      self.issuer = claims["iss"]
      self.subject = claims["sub"]
      update_from(claims)
    end
  end

  def update_from(claims)
    update!(name: claims["name"] || claims["preferred_username"], email: claims["email"])
  end

  # Leaves the provider as the only way in, and signs out the browsers that came in
  # with the password. A user without a provider couldn't sign in any more, so goes.
  def self.turn_off_passwords(keep:)
    transaction do
      with_password.where(issuer: nil).destroy_all
      with_password.find_each do |user|
        user.sessions.where(oidc_sid: nil).where.not(id: keep).destroy_all
        user.update!(username: nil, password_digest: nil)
      end
    end
  end

  # This user's record of a video, started if there isn't one
  def watch_of(video)
    watches.create_with(last_watched_at: Time.current).find_or_create_by!(video: video)
  end

  def label = name.presence || email.presence || username || subject

  private

  def take_watches_from(other)
    mine = watches.index_by(&:video_id)
    other.watches.each do |watch|
      mine[watch.video_id] ? mine[watch.video_id].absorb(watch) : watch.update!(user: self)
    end
  end
end
