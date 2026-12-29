class AddLoopMarkersToSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :settings, :loop_markers, :boolean, null: false, default: false
  end
end
