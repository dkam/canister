# What a Jellyfin server calls a show, or what the names of files do. Those have no
# server, and the external_id is from EpisodeName.
class ShowSource < ApplicationRecord
  belongs_to :show
  belongs_to :jellyfin_server, optional: true

  validates :external_id, presence: true, uniqueness: {scope: :jellyfin_server_id}
end
