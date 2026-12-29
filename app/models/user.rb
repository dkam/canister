# Someone who has signed in through the OpenID Connect provider. The provider
# decides who may use Canister, and everyone it lets in can do everything.
class User < ApplicationRecord
  has_many :sessions, dependent: :destroy

  # The subject names the same person for good. A name or an email can change.
  def self.from_claims(claims)
    user = find_or_initialize_by(issuer: claims["iss"], subject: claims["sub"])
    user.update!(name: claims["name"] || claims["preferred_username"], email: claims["email"])
    user
  end

  def label = name.presence || email.presence || subject
end
