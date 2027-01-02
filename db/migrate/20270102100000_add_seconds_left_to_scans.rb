# A guess at how long a scan has to go, nil until there's enough to go by
class AddSecondsLeftToScans < ActiveRecord::Migration[8.1]
  def change
    add_column :scans, :seconds_left, :integer
  end
end
