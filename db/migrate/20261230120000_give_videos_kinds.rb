# Every video is a film, TV, a music video, an extra or something else. The ones already
# here are sorted by where their files are, without reading them.
class GiveVideosKinds < ActiveRecord::Migration[8.1]
  class Item < ActiveRecord::Base
    self.table_name = "media_items"
    self.inheritance_column = nil
  end

  class Place < ActiveRecord::Base
    self.table_name = "libraries"
    self.inheritance_column = nil
  end

  def up
    add_column :media_items, :kind, :string
    # Whether somebody chose it, so that a scan leaves it alone
    add_column :media_items, :kind_chosen, :boolean, default: false, null: false
    # What the media server it's from says it is
    add_column :media_items, :source_kind, :string
    add_index :media_items, [:kind, :created_at]

    # Folders with a type of their own, as {"Video/MusicVideos" => "music_video"}
    add_column :libraries, :folder_kinds, :json, default: {}, null: false
    # Nil goes by the library's name. "video" only ever meant that nobody had chosen.
    change_column_null :libraries, :default_video_kind, true
    change_column_default :libraries, :default_video_kind, from: "video", to: nil
    execute "UPDATE libraries SET default_video_kind = NULL WHERE default_video_kind = 'video'"

    [Item, Place].each(&:reset_column_information)
    libraries = Place.all.index_by(&:id)
    Item.where(type: "Video").pluck(:id, :path, :library_id, :season_id, :made_from_marker)
      .group_by { |_, path, library_id, season_id, clip|
        VideoKind.from(path: path.to_s, library: libraries[library_id], episode: season_id.present?, clip: clip)
      }
      .each { |kind, rows| rows.each_slice(500) { |some| Item.where(id: some.map(&:first)).update_all(kind: kind) } }
  end

  def down
    execute "UPDATE libraries SET default_video_kind = 'video' WHERE default_video_kind IS NULL OR default_video_kind <> 'music_video'"
    change_column_default :libraries, :default_video_kind, from: nil, to: "video"
    change_column_null :libraries, :default_video_kind, false
    remove_column :libraries, :folder_kinds
    remove_index :media_items, [:kind, :created_at]
    remove_column :media_items, :source_kind
    remove_column :media_items, :kind_chosen
    remove_column :media_items, :kind
  end
end
