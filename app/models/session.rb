# A browser that is signed in. The cookie holds the token, so deleting the row
# signs the browser out.
class Session < ApplicationRecord
  LIFETIME = 30.days

  belongs_to :user
  has_secure_token :token, length: 43

  before_create { self.expires_at ||= LIFETIME.from_now }

  scope :active, -> { where(expires_at: Time.current..) }
  scope :expired, -> { where(expires_at: ...Time.current) }

  def self.find_by_cookie(token)
    active.find_by(token: token) if token.is_a?(String) && token.present?
  end
end
