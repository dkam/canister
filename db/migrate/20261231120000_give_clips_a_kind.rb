# Videos made from markers were "other", and now have a kind of their own
class GiveClipsAKind < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE media_items SET kind = 'clip' WHERE made_from_marker = TRUE AND kind = 'other' AND kind_chosen = FALSE"
  end

  def down
    execute "UPDATE media_items SET kind = 'other' WHERE kind = 'clip'"
    execute "UPDATE libraries SET default_video_kind = 'other' WHERE default_video_kind = 'clip'"
  end
end
