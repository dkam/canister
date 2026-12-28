class AddReachabilityToLibraries < ActiveRecord::Migration[8.1]
  def change
    add_column :libraries, :reachability, :string, default: "unknown", null: false
    add_column :libraries, :reachability_checked_at, :datetime
  end
end
