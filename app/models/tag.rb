class Tag < ApplicationRecord
  has_many :taggings
  has_many :media_items, through: :taggings, source: :taggable, source_type: "MediaItem"
  has_many :videos, -> { where(type: "Video") }, through: :taggings, source: :taggable, source_type: "MediaItem"
  has_many :images, -> { where(type: "Image") }, through: :taggings, source: :taggable, source_type: "MediaItem"

  has_many :video_markers, through: :taggings, source: :taggable, source_type: "VideoMarker"
  has_many :primary_video_markers, class_name: "VideoMarker", foreign_key: :primary_tag_id

  scoped_search on: [:name]
end
