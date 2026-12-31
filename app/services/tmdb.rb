# The Movie Database, where the posters and details of films and shows come from. See Tmdb::Client.
module Tmdb
  class Error < StandardError; end
  # TMDB doesn't accept the key
  class Unauthorized < Error; end
  class NotFound < Error; end
  # Asked too often. It's worth trying again.
  class Busy < Error; end

  # A title without what people leave out or write differently, to compare with another.
  # "The Good, the Bad & the Ugly" and "Good the Bad and the Ugly" are the same.
  def self.plain(title)
    title = title.to_s.unicode_normalize(:nfkc).downcase
    plain = I18n.transliterate(title, replacement: "").gsub("&", " and ").sub(/\A\s*the /, "").gsub(/[^a-z0-9]/, "")
    # Nothing is left of a title in another alphabet
    title.match?(/[^\p{Latin}\p{Common}]/) ? title.gsub(/[^\p{L}\p{N}]/, "") : plain
  end
end
