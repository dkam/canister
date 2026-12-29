class Tag < ApplicationRecord
  has_many :taggings
  has_many :media_items, through: :taggings, source: :taggable, source_type: "MediaItem"
  has_many :videos, -> { where(type: "Video") }, through: :taggings, source: :taggable, source_type: "MediaItem"
  has_many :images, -> { where(type: "Image") }, through: :taggings, source: :taggable, source_type: "MediaItem"

  has_many :video_markers, through: :taggings, source: :taggable, source_type: "VideoMarker"

  scoped_search on: [:name]
end
