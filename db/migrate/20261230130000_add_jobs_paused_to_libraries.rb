# Since when a library's jobs have been waiting for its files to be reachable, and why
class AddJobsPausedToLibraries < ActiveRecord::Migration[8.1]
  def change
    add_column :libraries, :jobs_paused_at, :datetime
    add_column :libraries, :jobs_paused_reason, :string
  end
end
