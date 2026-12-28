# The mixed grid sorts every type together, which the index on type and
# created_at can't help with.
class IndexMediaItemsOnCreatedAt < ActiveRecord::Migration[8.1]
  def change
    add_index :media_items, [:created_at, :id]
  end
end
