require "test_helper"

# One video kept in several places
class MediaCopiesTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  WEBDAV = "http://dav.test/"
  DATA = Random.new(1).bytes(300_000)

  setup do
    @dir = Pathname.new(Dir.mktmpdir("copies", Rails.root.join("tmp")))
    @one, @two = %w[one two].map { |name| local_library(name) }
    @remote = Library.create!(name: "Remote copies", path: WEBDAV, kind: "webdav", reachability: "reachable", reachability_checked_at: 1.minute.from_now)
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "a copy is listed in both libraries and shown once" do
    video = original
    copy_to(@two)

    assert_equal [[video], [video]], [@one.videos.to_a, Video.filter(library_id: @two.id.to_s).to_a]
    assert_equal 1, Video.where(id: video.id).count
    assert_equal [DATA.bytesize] * 2, video.media_files.pluck(:size)
    assert_equal %w[opensubtitles xxh64_samples_8x16k] * 2, video.media_files.flat_map { |file| file.checksums.pluck(:checksum_type).sort }
    assert_no_difference(["MediaFile.count", "Checksum.count"]) { copy_to(@two) }
  end

  test "files that differ only in the middle are different videos" do
    video = original
    changed = DATA.dup.tap { |data| data.setbyte(150_000, data.getbyte(150_000) ^ 1) }
    # Inside a sample
    start = (DATA.bytesize - FileSampler::SAMPLE_SIZE) * 3 / 7
    changed.setbyte(start, changed.getbyte(start) ^ 1)

    assert_difference("Video.count", 1) { copy_to(@two, changed) }
    other = Video.find_by!(library: @two)
    assert_equal video.checksum, other.checksum

    # Another copy of each goes to the right one
    copy_to(@two, changed, name: "again.mp4")
    assert_equal [1, 2], [video.media_files.count, other.media_files.count]
  end

  test "a remote copy matches a local one" do
    video = original
    serve("film.mp4")
    assert_no_difference("Video.count") { scan(@remote, "film.mp4") }
    assert_equal [@one, @remote].to_set, video.media_files.map(&:library).to_set
  end

  test "plays from a copy that can be reached, a local one first" do
    serve("film.mp4")
    scan(@remote, "film.mp4")
    video = Video.find_by!(library: @remote)
    assert_predicate video, :remote?

    copy_to(@one, name: "local.mkv")
    video = Video.find(video.id)
    assert_equal [true, "local.mkv", @remote], [video.local?, video.source_path, video.library]
    assert_equal file(@one, "local.mkv"), video.ffmpeg_input
    assert_equal DATA, video.each_stream_chunk(0..DATA.bytesize - 1).to_a.join

    File.delete(file(@one, "local.mkv"))
    video.reload
    assert_equal [true, "film.mp4"], [video.remote?, video.source_path]

    @remote.update_columns(reachability: "unreachable")
    refute_predicate Video.find(video.id), :backend_available?
  end

  test "cleanup removes a video only with its last copy" do
    video = original
    video.add_tag("cats")
    copy_to(@two)
    [@one, @two].each { |library| write(library, "other.txt", "keeps the library populated") }

    File.delete(file(@one, "film.mp4"))
    CleanService.new.start
    assert_equal [@two, "film.mp4", ["cats"], 1], [video.reload.library, video.path, video.tag_list, video.media_files.count]

    File.delete(file(@two, "film.mp4"))
    CleanService.new.start
    refute Video.exists?(video.id)
    refute MediaFile.exists?(media_item_id: video.id)
  end

  test "cleanup handles two copies in the same library going at once" do
    video = original
    copy_to(@one, name: "second.mp4")
    write(@one, "other.txt", "x")
    ["film.mp4", "second.mp4"].each { |name| File.delete(file(@one, name)) }

    CleanService.new.start
    refute Video.exists?(video.id)
  end

  test "removing a library keeps what is also in another" do
    video = original
    video.add_tag("cats")
    write(@one, "only.mp4", "a" * 100)
    scan(@one, "only.mp4")
    copy_to(@two)

    DestroyLibraryJob.perform_now(@one.id)

    refute Library.exists?(@one.id)
    refute Video.exists?(path: "only.mp4")
    assert_equal [@two, ["cats"]], [video.reload.library, video.tag_list]
    assert_equal [@two], video.media_files.map(&:library)
    assert_predicate video.checksum, :present?
  end

  test "a moved file takes its record along and drops it from the old library" do
    video = original
    FileUtils.mv(file(@one, "film.mp4"), file(@two, "moved.mp4"))
    write(@one, "other.txt", "x")
    scan(@two, "moved.mp4")

    assert_equal [@two, "moved.mp4"], [video.reload.library, video.path]
    assert_equal [["moved.mp4", @two.id]], video.media_files.pluck(:path, :library_id)
    assert_empty @one.videos
  end

  test "an original that can't be read leaves the copy for a later scan" do
    video = original
    FileUtils.mv(base(@one), "#{base(@one)}.away")
    assert_no_difference(["Video.count", "MediaFile.count"]) { copy_to(@two) }

    FileUtils.mv("#{base(@one)}.away", base(@one))
    scan(@two, "film.mp4")
    assert_equal 2, video.media_files.count
  end

  test "once compared, an offline copy can still be matched" do
    video = original
    copy_to(@two)
    [@one, @two].each { |library| FileUtils.rm_rf(base(library)) }

    third = local_library("three")
    copy_to(third)
    assert_equal 3, video.media_files.count
  end

  test "a file added by another scan in the meantime isn't added twice" do
    write(@one, "film.mp4", DATA)
    write(@two, "film.mp4", DATA)
    scanner = ScanService.new(path: "film.mp4", library: @two)
    hash = scanner.method(:calculate_checksum)
    matches = scanner.method(:items_with)
    looked = false
    scanner.define_singleton_method(:items_with) do |checksum|
      matches.call(checksum).tap do
        ScanService.new(path: "film.mp4", library: Library.find_by!(name: "one")).start unless looked
        looked = true
      end
    end

    assert hash.call
    assert_difference("Video.count", 1) { scanner.start }
    assert_equal 2, Video.find_by!(library: @one).media_files.count
  end

  test "somebody's copy of a clip is never taken for Canister's own file" do
    clip = original
    clip.update_columns(made_from_marker: true)
    copy_to(@two)
    clip.remove_file(clip.media_files.find_by!(library: @one))

    assert_equal [@two, false], [clip.library, clip.made_from_marker?]
  end

  test "images share copies too" do
    write(@one, "cat.png", DATA)
    scan(@one, "cat.png")
    image = Image.find_by!(path: "cat.png")
    write(@two, "same.png", DATA)
    scan(@two, "same.png")
    assert_equal [image], @two.images.to_a

    File.delete(file(@one, "cat.png"))
    assert_equal DATA, Image.find(image.id).read_file
  end

  private

  def original
    copy_to(@one)
    Video.find_by!(path: "film.mp4", library: @one)
  end

  def copy_to(library, data = DATA, name: "film.mp4")
    write(library, name, data)
    scan(library, name)
  end

  def local_library(name)
    Library.create!(name: name, path: "/#{@dir.relative_path_from(Rails.root)}/#{name}", kind: "local").tap { |library| FileUtils.mkdir_p(base(library)) }
  end

  def base(library) = library.backend.send(:base_path)

  def file(library, path) = File.join(base(library), path)

  def write(library, path, data) = File.binwrite(file(library, path), data)

  def scan(library, path) = ScanService.new(path: path, library: library).start

  def serve(path)
    stub_request(:head, "#{WEBDAV}#{path}").to_return(headers: {"Content-Length" => DATA.bytesize.to_s})
    stub_request(:get, "#{WEBDAV}#{path}").to_return do |request|
      from, to = request.headers["Range"].match(/\Abytes=(\d+)-(\d+)\z/).captures.map(&:to_i)
      {status: 206, body: DATA.byteslice(from..to)}
    end
  end
end
