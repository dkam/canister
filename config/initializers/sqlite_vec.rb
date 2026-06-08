require 'sqlite_vec'

# Wrapper so Rails 8's `extensions:` key in database.yml can load sqlite-vec.
# The Rails sqlite3 adapter constantizes the string and calls `.to_path` on it;
# the gem itself exposes the path as `SqliteVec.loadable_path`.
module SqliteVecExtension
  def self.to_path
    SqliteVec.loadable_path
  end
end
