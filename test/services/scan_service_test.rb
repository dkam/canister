require "test_helper"

class ScanServiceTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  WEBDAV = "http://dav.test/"

  setup do
    @dir = Pathname.new(Dir.mktmpdir("scan", Rails.root.join("tmp")))
    @one = local_library("one")
    @two = local_library("two")
    @remote = Library.create!(name: "Remote", path: WEBDAV, kind: "webdav")
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "indexes the same relative path in two libraries" do
    write(@one, "clip.mp4", "a" * 100)
    write(@two, "clip.mp4", "b" * 100)

    scan(@one, "clip.mp4")
    scan(@two, "clip.mp4")

    assert_equal [@one, @two].map(&:id).sort, Video.where(path: "clip.mp4").pluck(:library_id).sort
  end

  test "rescanning creates nothing new" do
    write(@one, "clip.mp4", "a" * 100)

    assert_difference("Video.count", 1) { 2.times { scan(@one, "clip.mp4") } }
  end

  test "files that are named as episodes become a show, from any library" do
    first, second, = {
      @one => "Lost.S01E01.Pilot.720p.mkv", @two => "Lost/Season 1/Lost - S01E02.mkv"
    }.map do |library, path|
      FileUtils.mkdir_p(File.dirname(file(library, path)))
      write(library, path, path * 10)
      scan(library, path)
      Video.find_by!(path: path)
    end

    show = Show.sole
    assert_equal ["Lost", [first, second]], [show.title, show.seasons.sole.episodes.order(:episode_number).to_a]
    assert_equal ["Pilot", "Episode 2", nil], [first.display_title, second.display_title, first.title]

    # What's been changed by hand stays, and it's still the same show
    show.update!(title: "Lost, the good years")
    first.update!(title: "My title")
    write(@one, "lost.s01e03.mkv", "c" * 100)
    [first.path, "lost.s01e03.mkv"].each { |path| scan(@one, path) }
    assert_equal [show, "My title", 3], [Show.sole, first.reload.title, show.episodes.count]
  end

  test "videos found before their names were read are filed by the next scan" do
    write(@one, "Lost S01E01.mp4", "a" * 100)
    scan(@one, "Lost S01E01.mp4")
    video = Video.find_by!(path: "Lost S01E01.mp4")
    video.update!(season: nil, episode_number: nil, title: nil)
    Show.destroy_all
    scan(@one, video.path)
    assert_equal "Lost", video.reload.show.title
  end

  test "a file that's renamed as an episode joins its show" do
    write(@one, "History Man.mkv", "a" * 100)
    scan(@one, "History Man.mkv")
    video = Video.find_by!(path: "History Man.mkv")
    assert_nil video.season

    FileUtils.mkdir_p(file(@one, "Absolute Power"))
    FileUtils.mv(file(@one, "History Man.mkv"), file(@one, "Absolute Power/S01E01-History Man.mkv"))
    scan(@one, "Absolute Power/S01E01-History Man.mkv")
    assert_equal ["Absolute Power", "S1 E1", "History Man"], [video.reload.show.title, video.episode_label, video.display_title]
  end

  test "a library that's told it has no shows makes its episodes ordinary videos again" do
    write(@one, "Lost S01E01 Pilot.mp4", "a" * 100)
    scan(@one, "Lost S01E01 Pilot.mp4")
    video = Show.sole.episodes.sole
    @one.update!(find_shows: false)
    2.times { scan(@one, video.path) }
    assert_equal [nil, nil, "Lost S01E01 Pilot"], [video.reload.season_id, video.episode_number, video.display_title]
    assert_empty Show.all
  end

  test "clips and music videos aren't episodes, whatever they're called" do
    write(@one, "Lost S01E01.mp4", "a" * 100)
    scan(@one, "Lost S01E01.mp4")
    Video.find_by!(path: "Lost S01E01.mp4").update!(season: nil, made_from_marker: true)
    @two.update!(default_video_kind: "music_video")
    write(@two, "Band 1x02.mp4", "b" * 100)
    [[@one, "Lost S01E01.mp4"], [@two, "Band 1x02.mp4"]].each { |library, path| scan(library, path) }
    assert_empty Video.where.not(season_id: nil)
  end

  test "a zip file becomes a gallery" do
    write(@one, "photos.zip", "z" * 100)

    assert_difference("Gallery.count", 1) { scan(@one, "photos.zip") }
  end

  test "a moved file keeps its record and follows it to the new library" do
    write(@one, "old.mp4", "a" * 100)
    write(@one, "other.mp4", "b" * 100)
    scan(@one, "old.mp4")
    video = Video.find_by!(path: "old.mp4", library: @one)

    FileUtils.mv(file(@one, "old.mp4"), file(@two, "new.mp4"))
    assert_no_difference("Video.count") { scan(@two, "new.mp4") }

    assert_equal ["new.mp4", @two], [video.reload.path, video.library]
  end

  test "a copy leaves the original record alone" do
    write(@one, "clip.mp4", "a" * 100)
    write(@two, "copy.mp4", "a" * 100)
    scan(@one, "clip.mp4")

    assert_no_difference("Video.count") { scan(@two, "copy.mp4") }
    assert Video.exists?(path: "clip.mp4", library: @one)
  end

  test "an unreachable original is not treated as moved" do
    write(@one, "clip.mp4", "a" * 100)
    write(@two, "copy.mp4", "a" * 100)
    scan(@one, "clip.mp4")
    FileUtils.rm_rf(base(@one))

    scan(@two, "copy.mp4")
    assert Video.exists?(path: "clip.mp4", library: @one)
  end

  test "an imported video without a library is adopted by the scan" do
    write(@one, "clip.mp4", "a" * 100)
    video = Video.new(path: "clip.mp4")
    video.checksums.build(checksum_type: :opensubtitles, hash_value: checksum(@one, "clip.mp4"))
    video.save!

    assert_no_difference("Video.count") { scan(@one, "clip.mp4") }
    assert_equal @one, video.reload.library
  end

  test "images and GIFs become images, whatever the case of their extension" do
    write(@one, "cat.gif", "a" * 100)
    write(@one, "PHOTO.JPG", "b" * 100)
    write(@one, "clip.mp4", "c" * 100)

    assert_enqueued_jobs 2, only: GenerateThumbnailJob do
      ScanService.run(library_id: @one.id)
    end

    assert_equal ["PHOTO.JPG", "cat.gif"], @one.images.pluck(:path).sort
    assert_equal ["clip.mp4"], @one.videos.pluck(:path)
  end

  test "a library can leave images out" do
    write(@one, "poster.jpg", "a" * 100)
    write(@one, "clip.mp4", "b" * 100)
    @one.update!(scan_images: false)

    ScanService.run(library_id: @one.id)
    assert_equal ["clip.mp4"], @one.media_items.pluck(:path)
  end

  test "a moved image keeps its tags" do
    write(@one, "old.png", "a" * 100)
    write(@one, "other.png", "b" * 100)
    scan(@one, "old.png")
    image = Image.find_by!(path: "old.png")
    image.add_tag("cats")

    FileUtils.mv(file(@one, "old.png"), file(@two, "new.png"))
    assert_no_difference("Image.count") { scan(@two, "new.png") }

    assert_equal ["new.png", @two, ["cats"]], [image.reload.path, image.library, image.tag_list]
  end

  test "remote hashes match local ones on either side of 64 KB" do
    [1, 100, 65_535, 65_536, 65_537, 200_000].each do |size|
      data = Random.new(size).bytes(size)
      write(@one, "f.mp4", data)
      serve("f.mp4", data)

      assert_equal checksum(@one, "f.mp4"), checksum(@remote, "f.mp4"), "#{size} bytes"
    end
  end

  test "failed remote reads create no records" do
    serve("bad.mp4", "x" * 100)
    stub_request(:get, "#{WEBDAV}bad.mp4").to_return(status: 503)

    assert_no_difference("Video.count") do
      assert_raises(OpenSubtitlesHash::Error) { scan(@remote, "bad.mp4") }
    end
  end

  test "a server that ignores Range is an error, not a wrong hash" do
    serve("big.mp4", "x" * 200_000)
    stub_request(:get, "#{WEBDAV}big.mp4").to_return(status: 200, body: "x" * 200_000)

    assert_raises(OpenSubtitlesHash::Error) { checksum(@remote, "big.mp4") }
  end

  test "rescanning repairs an all-zero hash" do
    write(@one, "clip.mp4", "a" * 100)
    scan(@one, "clip.mp4")
    video = Video.find_by!(path: "clip.mp4", library: @one)
    good = video.checksum
    video.checksums.first.update!(hash_value: "0" * 16)

    scan(@one, "clip.mp4")
    assert_equal good, video.checksum
  end

  private

  def local_library(name)
    path = "/#{@dir.relative_path_from(Rails.root)}/#{name}"
    Library.create!(name: name, path: path, kind: "local").tap { |l| FileUtils.mkdir_p(base(l)) }
  end

  def base(library) = library.backend.send(:base_path)

  def file(library, path) = File.join(base(library), path)

  def write(library, path, data) = File.binwrite(file(library, path), data)

  def scan(library, path) = ScanService.new(path: path, library: library).start

  def checksum(library, path) = ScanService.new(path: path, library: library).send(:calculate_checksum)

  def serve(path, data)
    stub_request(:head, "#{WEBDAV}#{path}").to_return(headers: {"Content-Length" => data.bytesize.to_s})
    stub_request(:get, "#{WEBDAV}#{path}").to_return do |request|
      from, to = request.headers["Range"].match(/\Abytes=(\d+)-(\d+)\z/).captures.map(&:to_i)
      {status: 206, body: data.byteslice(from..to)}
    end
  end
end
