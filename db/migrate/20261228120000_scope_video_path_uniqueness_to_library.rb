class ScopeVideoPathUniquenessToLibrary < ActiveRecord::Migration[8.1]
  def change
    remove_index :videos, :path, unique: true
    add_index :videos, [:library_id, :path], unique: true
    # Covered by the composite index above.
    remove_index :videos, :library_id
  end
end
