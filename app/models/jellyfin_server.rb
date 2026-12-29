# A Jellyfin server that Canister is signed in to as an ordinary user, often somebody
# else's. The libraries picked from it are each a Library, sharing this sign-in.
#
# access_token is nil when nobody is signed in: before the first sign-in, and after the
# server stops accepting the token.
class JellyfinServer < ApplicationRecord
  # The kinds of Jellyfin library with videos in them. Mixed ones have no kind.
  VIDEO_LIBRARIES = ["movies", "tvshows", "musicvideos", "homevideos", nil].freeze

  has_many :libraries, dependent: :restrict_with_error
  has_many :show_sources, dependent: :delete_all

  validates :name, :url, :jellyfin_id, presence: true

  before_validation { self.device_id ||= SecureRandom.uuid }
  # Never send a token to an address it didn't come from
  before_save -> { self.access_token = nil }, if: -> { url_changed? && !access_token_changed? }

  # The server at an address, new or already known. Raises Jellyfin::Error.
  def self.at(address)
    url, info = Jellyfin::Client.locate(address)
    find_or_initialize_by(jellyfin_id: info["Id"]).tap do |server|
      server.name ||= info["ServerName"].presence || URI(url).host
      server.url = url
    end
  end

  def client
    Jellyfin::Client.new(url: url, device_id: device_id, token: access_token)
  end

  def signed_in? = access_token.present?

  def sign_in(username, password)
    save!
    signed_in_with(client.sign_in(username, password))
  end

  def finish_quick_connect(secret)
    return false unless client.quick_connect_approved?(secret)

    signed_in_with(client.sign_in_with_quick_connect(secret))
  end

  # Whether the server answers and still accepts the sign-in. Never raises.
  def check
    return false unless signed_in?

    remember_user(client.me)
    true
  rescue Jellyfin::Unauthorized
    signed_out!
    false
  rescue Jellyfin::Error => e
    Rails.logger.warn("Jellyfin server #{name} (#{url}) unreachable: #{e.message}")
    false
  end

  # Not if somebody has signed in again since this copy was loaded
  def signed_out!
    self.class.where(id: id, access_token: access_token).update_all(access_token: nil)
    reload
  end

  # The server's libraries that have videos, as id and name
  def available_libraries
    client.views(user_id: user_id)
      .select { |view| VIDEO_LIBRARIES.include?(view["CollectionType"]) && view["Id"].to_s.match?(Jellyfin::Client::ID) }
      .map { |view| view.values_at("Id", "Name") }
  rescue Jellyfin::Unauthorized
    signed_out!
    raise
  end

  def library_path(view_id) = "jellyfin://#{jellyfin_id}/#{view_id}"

  def add_library(view_id, view_name)
    libraries.create!(kind: "jellyfin", name: "#{view_name} (#{name})", path: library_path(view_id), read_only: true)
  end

  # Tells the server to forget the token
  def sign_out
    client.sign_out if signed_in?
  rescue Jellyfin::Error => e
    Rails.logger.warn("Couldn't sign out of #{name}: #{e.message}")
  end

  private

  def signed_in_with(answer)
    self.access_token = answer.fetch("AccessToken")
    remember_user(answer.fetch("User"))
    libraries.update_all(reachability: "unknown", reachability_checked_at: nil)
    true
  end

  def remember_user(user)
    update!(user_id: user["Id"], username: user["Name"],
      allows_downloads: user.dig("Policy", "EnableContentDownloading") == true)
  end
end
