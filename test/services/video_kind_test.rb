require "test_helper"

class VideoKindTest < ActiveSupport::TestCase
  test "goes by the library, the folder and the file's name" do
    movies, sleeper = library("Movies"), library("Sleeper", "s3://media")
    {
      [movies, "Heat (1995)/Heat.mkv"] => "movie",
      # The folder of the film itself says "Extras", and isn't one
      [movies, "12 Angry Men (1957) + Extras (1080p x265)/12 Angry Men (1957).mkv"] => "movie",
      [movies, "12 Angry Men (1957) + Extras (1080p x265)/Featurettes/Menu Art.mkv"] => "extra",
      [movies, "Nausicaä (1984)/Featurettes/Box Set Extras/Yuki's Sun (1972).mkv"] => "extra",
      [movies, "Naked.Lunch.1991/sample.mkv"] => "extra",
      [movies, "Die Hard/Sample/die.hard.1988.mkv"] => "extra",
      [movies, "Stand by Me/Sample,Screens/Stand by Me.mkv"] => "extra",
      [movies, "Jobs.2013/Jobs.2013.Sample.mp4"] => "extra",
      [movies, "The Thing (1982)/The Thing (1982).HD-trailer.mp4"] => "extra",
      [movies, "Trailer Park of Terror (2008)/Trailer Park of Terror.mkv"] => "movie",
      [sleeper, "Video/MusicVideos/Madonna - Vogue.mkv"] => "music_video",
      [sleeper, "Video/Music Videos/Moby - Trailer.mkv"] => "music_video",
      [sleeper, "Video/Movies/Heat.mkv"] => "movie",
      [sleeper, "Video/Holiday.mp4"] => "other",
      [nil, "/videos/Films/Heat.mkv"] => "movie",
      [nil, "/old/clip.mp4"] => "other"
    }.each { |(library, path), kind| assert_equal kind, VideoKind.from(path: path, library: library), path }
  end

  test "a library without a type goes by its name, then its folder" do
    {
      "TV Shows (Cerberus)" => "tv", "Films" => "movie", "Music Videos" => "music_video", "Movies & TV" => "movie", "Bits" => "other"
    }.each { |name, kind| assert_equal kind, VideoKind.of_library(library(name)), name }
    assert_equal "movie", VideoKind.of_library(library("Prowl", "/videos/Movies"))
    assert_equal "other", VideoKind.of_library(library("Movies", default_video_kind: "other"))
  end

  test "folders that were given a type win, the nearest first" do
    sleeper = library("Sleeper", folder_kinds: {"Video" => "movie", "/video/Gigs/" => "music_video", "Video/MusicVideos" => "other"})
    assert_equal %w[movie music_video other other],
      ["Video/Heat.mkv", "Video/Gigs/Live.mkv", "Video/MusicVideos/a.mkv", "Videos/b.mkv"].map { |path| VideoKind.from(path: path, library: sleeper) }
    # One that's only named after a type counts too, if it's nearer
    assert_equal "tv", VideoKind.from(path: "Video/TV Shows/Lost.mkv", library: sleeper)
    # And over what a server says
    assert_equal %w[music_video tv], ["Video/Gigs/a.mkv", "Else/a.mkv"].map { |path| VideoKind.from(path: path, library: sleeper, source: "tv") }
  end

  test "episodes are TV and clips are other, wherever they are" do
    movies = library("Movies")
    assert_equal "tv", VideoKind.from(path: "Lost S01E01.mkv", library: movies, episode: true)
    assert_equal "other", VideoKind.from(path: "clips/chase.mp4", library: movies, clip: true)
    assert_equal "movie", VideoKind.from(path: "Extras/film.mkv", library: movies, source: "movie")
  end

  def library(name, path = "/#{name.parameterize}", **) = Library.new(name: name, path: path, kind: "local", **)
end
