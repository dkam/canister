# Lets apps made for Jellyfin use Canister. The routes are under /jellyfin, and are
# the ones Rivulet asks for. See "Jellyfin Apps" in CLAUDE.md.
module JellyfinApi
  # Apps check these before they connect. The routes here are as they are in this
  # version of Jellyfin.
  PRODUCT = "Jellyfin Server"
  VERSION = "12.1.0"
end
