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
    user.update!(name: claims["name"] || claims["preferred_username"], email: claims["email"])
    user
  end

  def label = name.presence || email.presence || username || subject
end
