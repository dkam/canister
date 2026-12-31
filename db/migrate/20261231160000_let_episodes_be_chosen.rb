# Whether somebody said which episode a video is, so that scans leave it there
class LetEpisodesBeChosen < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :episode_chosen, :boolean, default: false, null: false
  end
end
