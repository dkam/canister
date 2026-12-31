require "test_helper"

class EpisodeNameTest < ActiveSupport::TestCase
  def parse(path, **) = EpisodeName.parse(path, **)

  # [show, season, episode, last episode, title]
  def said(path)
    episode = parse(path) and [episode.show[:title], episode.season_number, episode.number, episode.last_number, episode.title]
  end

  {
    "Lost (2004)/Season 1/Lost - S01E02 - Tabula Rasa.mkv" => ["Lost", 1, 2, nil, "Tabula Rasa"],
    "Lost.S01E02.Tabula.Rasa.1080p.WEB-DL.x264-GRP.mkv" => ["Lost", 1, 2, nil, "Tabula Rasa"],
    "Lost.S01E02.1080p.BluRay.mkv" => ["Lost", 1, 2, nil, "Episode 2"],
    "Lost/lost.s01e02.mkv" => ["lost", 1, 2, nil, "Episode 2"],
    "Lost/S01E02.mkv" => ["Lost", 1, 2, nil, "Episode 2"],
    "Lost.S01.720p.HDTV/S01E02.mkv" => ["Lost", 1, 2, nil, "Episode 2"],
    "Lost/Season 01/02 - Tabula Rasa.mkv" => ["Lost", 1, 2, nil, "Tabula Rasa"],
    "Lost/S2/Episode 4.mkv" => ["Lost", 2, 4, nil, "Episode 4"],
    "Lost/Specials/03 Recap.mkv" => ["Lost", 0, 3, nil, "Recap"],
    "Lost/Specials/Lost S00E03 Recap.mkv" => ["Lost", 0, 3, nil, "Recap"],
    "Lost Season 1/Lost 1x02 Tabula Rasa.avi" => ["Lost", 1, 2, nil, "Tabula Rasa"],
    "TV/Lost - 1x02.avi" => ["Lost", 1, 2, nil, "Episode 2"],
    "Lost S01E01E02 Pilot.mkv" => ["Lost", 1, 1, 2, "Pilot"],
    "Lost S01E01-E03 Pilot.mkv" => ["Lost", 1, 1, 3, "Pilot"],
    "Lost.S01E01-02.Pilot.mkv" => ["Lost", 1, 1, 2, "Pilot"],
    "Lost S01E01-1080p.mkv" => ["Lost", 1, 1, nil, "Episode 1"],
    "Mr. Robot/Season 1/Mr. Robot - S01E01 - eps1.0_hello.mov.mkv" => ["Mr. Robot", 1, 1, nil, "eps1.0_hello.mov"],
    "Farm S01E03 Charlotte's Web.mkv" => ["Farm", 1, 3, nil, "Charlotte's Web"],
    "1923/1923 S01E01.mkv" => ["1923", 1, 1, nil, "Episode 1"],
    "Absolute Power/1e01-History Man.mkv" => ["Absolute Power", 1, 1, nil, "History Man"],
    "Absolute Power/1e04-Mr. Fox.mkv" => ["Absolute Power", 1, 4, nil, "Mr. Fox"],
    "Absolute Power/2e01-e02 Finale.mkv" => ["Absolute Power", 2, 1, 2, "Finale"],
    "Absolute Power/S01E01-History Man.mkv" => ["Absolute Power", 1, 1, nil, "History Man"],
    "24.S01E05.mkv" => ["24", 1, 5, nil, "Episode 5"]
  }.each do |path, expected|
    test("reads #{path}") { assert_equal expected, said(path) }
  end

  [
    "Heat (1995).mkv", "Blade.Runner.2049.2017.1080p.x264.mkv", "clip 1920x1080.mp4", "Holiday/02 Beach.mp4", "IMG_2x04a.mp4",
    "Clips/0b5f3c1a-77d2-4e12-9c3e-5d1f6a7b8c9d.mp4", "Clips/3e12f0a9.mp4",
    "Se7en.mkv", "Lost/Sample/Lost.S01E02.mkv", "lost.s01e02.sample.mkv", "Lost/Season 1/Trailer.mkv", "2004-09-22 12.30.mp4"
  ].each do |path|
    test("#{path} isn't an episode") { assert_nil said(path) }
  end

  test "takes the year and the ids of the show from its folder" do
    show = parse("Lost (2004) {tvdb-73739} [imdbid-tt0411008]/Season 1/S01E01.mkv").show
    assert_equal ["Lost", Date.new(2004), "73739", "tt0411008", nil], show.values_at(:title, :date, :tvdb_id, :imdb_id, :tmdb_id)
  end

  test "names that differ in capitals and dots are one show" do
    keys = ["Mr. Robot/Season 1/S01E01.mkv", "mr.robot.S01E02.mkv", "Mr Robot - S01E03.mkv"].map { |path| parse(path).show_id }
    assert_equal ["mr robot"], keys.uniq
  end

  test "a library of one show gives it its name" do
    assert_equal "Lost", parse("Season 1/S01E01.mkv", library_name: "Lost").show[:title]
    assert_nil parse("S01E01.mkv")
  end
end
