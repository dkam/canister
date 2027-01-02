class LetFaceGroupsBeCombined < ActiveRecord::Migration[8.1]
  def change
    # The ids of the questions somebody combined into this one
    add_column :face_groups, :combined_from, :json, default: [], null: false
  end
end
