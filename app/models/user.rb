# Someone who may use Canister, and do everything in it. Either the OpenID Connect
# provider let them in, or they claimed Canister with a username and password.
class User < ApplicationRecord
  has_many :sessions, dependent: :destroy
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

  def label = name.presence || email.presence || username || subject
end
