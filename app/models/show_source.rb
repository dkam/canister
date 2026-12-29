# What a Jellyfin server calls a show
class ShowSource < ApplicationRecord
  belongs_to :show
  belongs_to :jellyfin_server

  validates :external_id, presence: true, uniqueness: {scope: :jellyfin_server_id}
end
