# App-wide settings, kept in a single row. Read them with Setting.current, which
# has the defaults until something is saved.
class Setting < ApplicationRecord
  normalizes :visage_url, with: ->(url) { url.strip.chomp("/").presence }

  validate :visage_url_is_http

  def self.current = first || new

  def visage_server = visage_url || Faces::VisageClient::CLOUD_URL

  def visage_cloud? = visage_url.nil?

  private

  def visage_url_is_http
    return if visage_url.nil?

    uri = URI.parse(visage_url)
    errors.add(:visage_url, "must start with http:// or https://") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:visage_url, "isn't a valid address")
  end
end
