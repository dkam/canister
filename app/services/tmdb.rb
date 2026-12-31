# The Movie Database, where films' posters and details come from. See Tmdb::Client.
module Tmdb
  class Error < StandardError; end
  # TMDB doesn't accept the key
  class Unauthorized < Error; end
  class NotFound < Error; end
  # Asked too often. It's worth trying again.
  class Busy < Error; end
end
