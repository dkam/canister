# Answers as a Jellyfin 12.4 server does, cut down to what Canister reads
module JellyfinTestHelper
  URL = "https://jelly.test"
  SERVER_ID = "f898182727e949409c95f2e4989f874b"
  USER_ID = "2d50bd7891d44f74a0b8a275d723a5b6"
  VIEW_ID = "f137a2dd21bbc1b99aa5c0f6bf02a805"
  FILE_ID = "232f4000572a5b2fb7f59b3bddf7c14b"

  SHOW_ID = "5" * 32

  def signed_in_server(**attributes)
    JellyfinServer.create!(name: "Sam's", url: URL, jellyfin_id: SERVER_ID, user_id: USER_ID, username: "dan",
      access_token: "token", **attributes)
  end

  def stub_jellyfin(method, path, body = nil, status: 200, query: nil)
    stub = stub_request(method, "#{URL}#{path}")
    stub = stub.with(query: query) if query
    stub.to_return(status: status, body: body.is_a?(String) ? body : body&.to_json, headers: {"Content-Type" => "application/json"})
  end

  def jellyfin_user(downloads: false)
    {"Id" => USER_ID, "Name" => "dan", "Policy" => {"EnableContentDownloading" => downloads}}
  end

  def stub_views(*views)
    views = [["Movies", VIEW_ID, "movies"]] if views.empty?
    stub_jellyfin(:get, "/UserViews", {"Items" => views.map { |name, id, type| {"Name" => name, "Id" => id, "CollectionType" => type} }},
      query: {userId: USER_ID})
  end

  def stub_items(items, start: 0)
    stub_jellyfin(:get, "/Items", {"Items" => items}, query: hash_including("parentId" => VIEW_ID, "userId" => USER_ID, "startIndex" => start.to_s))
  end

  # After stub_items, whose stub would answer this as well
  def stub_series(shows)
    stub_jellyfin(:get, "/Items", {"Items" => shows}, query: hash_including("parentId" => VIEW_ID, "includeItemTypes" => "Series"))
  end

  def jellyfin_show(**attributes)
    {"Name" => "Lost", "Id" => SHOW_ID, "Type" => "Series"}.merge(attributes.stringify_keys)
  end

  # An episode of that show, with its file
  def jellyfin_episode(season, number, name, bytes, **attributes)
    id = format("%032x", season * 100 + number)
    stub_jellyfin_file(bytes, id: id)
    jellyfin_film(name: name, id: id, path: "/tv/Lost/#{season}x#{number}.mp4", size: bytes.bytesize, Type: "Episode",
      SeriesName: "Lost", SeriesId: SHOW_ID, ParentIndexNumber: season, IndexNumber: number, **attributes)
  end

  def jellyfin_film(name: "Heat", id: FILE_ID, path: "/media/Heat (1995)/Heat.mp4", size: 200_000, **attributes)
    {"Name" => name, "Id" => id, "Type" => "Movie", "MediaSources" => [jellyfin_source(id: id, path: path, size: size)]}
      .merge(attributes.stringify_keys)
  end

  def jellyfin_source(id: FILE_ID, path: "/media/Heat (1995)/Heat.mp4", size: 200_000, **attributes)
    {
      "Protocol" => "File", "Id" => id, "Path" => path, "Size" => size, "Name" => "Heat", "Container" => "mp4",
      "IsRemote" => false, "VideoType" => "VideoFile", "RunTimeTicks" => 400_000_000, "Bitrate" => 1_900_000,
      "MediaStreams" => [
        {"Type" => "Video", "Codec" => "h264", "Width" => 1920, "Height" => 1080, "RealFrameRate" => 25},
        {"Type" => "Audio", "Codec" => "aac"}
      ]
    }.merge(attributes.stringify_keys)
  end

  # The original file, served in ranges like the real one
  def stub_jellyfin_file(bytes, id: FILE_ID)
    stub_request(:get, "#{URL}/Videos/#{id}/stream").with(query: {static: "true", mediaSourceId: id}).to_return do |request|
      from, to = request.headers["Range"].scan(/\d+/).map(&:to_i)
      {status: 206, body: bytes[from..to], headers: {"Content-Range" => "bytes #{from}-#{to}/#{bytes.bytesize}"}}
    end
  end
end
