require "test_helper"

class FileCopierTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  WEBDAV = "http://dav.test/"
  DATA = Random.new(1).bytes(300_000)

  setup do
    @dir = Pathname.new(Dir.mktmpdir("copier", Rails.root.join("tmp")))
    @library = local_library("films")
    @remote = Library.create!(name: "Friend", path: WEBDAV, kind: "webdav", reachability: "reachable", reachability_checked_at: 1.hour.from_now)
    @video = Video.create!(title: "Film", path: "movies/film.mkv", library: @remote)
    @requests = []
    @etag = '"one"'
    serve
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "the copy becomes another place the video is kept" do
    @video.add_tag("cats")
    copy = start
    perform_enqueued_jobs

    assert_equal DATA, File.binread(destination)
    file = @video.media_files.find_by!(library: @library)
    assert_equal ["movies/film.mkv", DATA.bytesize], [file.path, file.size]
    assert_equal %w[opensubtitles xxh64_samples_8x16k], file.checksums.pluck(:checksum_type).sort
    assert_equal [@remote, ["cats"]], [@video.reload.library, @video.tag_list]
    assert_predicate @video, :local?
    refute FileCopy.exists?(copy.id)
    assert_equal ["film.mkv"], Dir.children(File.dirname(destination))

    assert_no_difference(["Video.count", "MediaFile.count"]) { ScanService.run(library_id: @library.id) }
  end

  test "a dropped connection is picked up from where it stopped" do
    copy = start
    @cut_at = 100_000
    run_copy(copy)

    assert_equal ["waiting", "unreadable", 100_000], [copy.status, copy.problem, copy.bytes_copied]
    assert_equal DATA.byteslice(0, 100_000), File.binread(copy.partial_path)
    refute File.exist?(destination)
    assert_enqueued_with(job: CopyFileJob, args: [copy.id])
    assert_empty @library.backend.list_files(extensions: Canister::MEDIA_EXTENSIONS)

    @cut_at = nil
    @requests.clear
    run_copy(copy)
    assert_equal 100_000, @requests.first.begin
    assert_equal DATA, File.binread(destination)
  end

  test "bytes that may not have reached the disk are fetched again" do
    copy = start
    @cut_at = 100_000
    run_copy(copy)
    File.open(copy.partial_path, "ab") { |file| file.write("\0" * 50_000) }

    @cut_at = nil
    run_copy(copy)
    assert_equal DATA, File.binread(destination)
  end

  test "a partial file that has gone means starting again" do
    copy = start
    @cut_at = 100_000
    run_copy(copy)
    File.delete(copy.partial_path)

    @cut_at = nil
    run_copy(copy)
    assert_equal DATA, File.binread(destination)
  end

  test "large files are fetched in several ranges" do
    copy = start
    with_constant(FileCopier, :RANGE_SIZE, 70_000) { run_copy(copy) }

    assert_equal [0, 70_000, 140_000, 210_000, 280_000], @requests.select { |range| range.size >= 20_000 }.map(&:begin)
    assert_equal DATA, File.binread(destination)
  end

  test "it stops trying after a while, and can be resumed" do
    copy = start
    @cut_at = 0
    FileCopy::RETRY_DELAYS.each do
      run_copy(copy)
      assert_predicate copy, :waiting?
    end
    run_copy(copy)
    assert_predicate copy, :paused?
    assert_no_changes(-> { copy.reload.status }) { run_copy(copy) }

    @cut_at = nil
    assert_enqueued_with(job: CopyFileJob) { copy.resume }
    run_copy(copy)
    assert_equal DATA, File.binread(destination)
  end

  test "progress earns it a fresh set of tries" do
    copy = start
    copy.update!(failures: 5)
    @cut_at = 100_000
    run_copy(copy)
    assert_equal ["waiting", 1], [copy.status, copy.failures]
  end

  test "a source that changed between tries starts again" do
    copy = start
    @cut_at = 100_000
    run_copy(copy)

    @cut_at = nil
    @etag = '"two"'
    @data = DATA.reverse
    run_copy(copy)
    assert_equal DATA.reverse, File.binread(destination)
  end

  test "a source that changes during the copy is never published" do
    copy = start
    @after_download = -> { @etag = '"two"' }
    run_copy(copy)

    assert_equal ["paused", "changed", 0], [copy.status, copy.problem, copy.bytes_copied]
    refute File.exist?(destination)
  end

  test "a copy that doesn't match is never published" do
    copy = start
    @after_download = -> { @data = DATA.reverse }
    run_copy(copy)

    assert_equal ["paused", "mismatch", 0], [copy.status, copy.problem, copy.bytes_copied]
    refute File.exist?(destination)
    assert_equal 1, @video.media_files.count
  end

  test "an existing file is never replaced" do
    write(destination, "somebody's file")
    copy = start
    run_copy(copy)

    assert_equal %w[paused name_taken], [copy.status, copy.problem]
    assert_equal "somebody's file", File.binread(destination)
  end

  test "nor is one that turns up during the copy" do
    [false, true].each do |no_hard_links|
      copy = start
      @after_download = -> { write(destination, "somebody's file") }
      without_hard_links(no_hard_links) { run_copy(copy) }

      assert_equal %w[paused name_taken], [copy.status, copy.problem]
      assert_equal "somebody's file", File.binread(destination)
      File.delete(destination)
      copy.destroy!
    end
  end

  test "works on a disk without hard links" do
    copy = start
    without_hard_links(true) { run_copy(copy) }

    assert_equal DATA, File.binread(destination)
    assert_equal 2, @video.media_files.count
    assert_equal ["film.mkv"], Dir.children(File.dirname(destination))
  end

  test "a crash between publishing and recording is put right" do
    copy = start
    write(destination, DATA)
    write(copy.partial_path, DATA)
    run_copy(copy)

    assert_equal 2, @video.media_files.count
    assert_equal ["film.mkv"], Dir.children(File.dirname(destination))
    assert_empty(@requests.select { |range| range.size > FileSampler::SAMPLE_SIZE })
  end

  test "needs enough free space, with some to spare" do
    copy = start
    copier = FileCopier.new(FileCopy.find(copy.id))
    copier.define_singleton_method(:free_space) { DATA.bytesize + 100.megabytes }
    copier.call

    assert_equal %w[paused no_space], [copy.reload.status, copy.problem]
    assert_empty(@requests)
  end

  test "knows how much space is free" do
    free = FileCopier.new(FileCopy.new(library: @library, path: "film.mkv")).send(:free_space)
    assert_operator free, :>, 1.megabyte
  end

  test "a full disk pauses it" do
    copy = start
    copier = FileCopier.new(FileCopy.find(copy.id))
    copier.define_singleton_method(:save) { @position.to_i.positive? ? raise(Errno::ENOSPC) : super() }
    with_constant(FileCopier, :SAVE_EVERY, 0) { copier.call }
    assert_equal %w[paused no_space], [copy.reload.status, copy.problem]
  end

  test "doesn't write to a disk that isn't mounted" do
    @library.media_files.create!(media_item: Video.create!(path: "x.mp4", library: @remote), path: "x.mp4")
    copy = start
    run_copy(copy)
    assert_equal %w[paused unwritable], [copy.status, copy.problem]

    FileUtils.rm_rf(base)
    copy.resume
    run_copy(copy)
    assert_equal %w[paused unwritable], [copy.status, copy.problem]
    refute File.exist?(base)
  end

  test "cancelling stops the download and leaves nothing behind" do
    copy = start
    @during_download = -> { FileCopy.find(copy.id).destroy! }
    with_constant(FileCopier, :SAVE_EVERY, 0) { FileCopier.new(FileCopy.find(copy.id)).call }

    assert_empty Dir.children(File.dirname(destination))
    assert_equal 1, @video.media_files.count
  end

  test "a second worker takes over from the first" do
    copy = start
    second = nil
    @during_download = -> do
      @during_download = nil
      second = FileCopy.find(copy.id).tap(&:claim)
    end
    with_constant(FileCopier, :SAVE_EVERY, 0) { FileCopier.new(FileCopy.find(copy.id)).call }

    assert_equal ["running", second.run], copy.reload.then { |now| [now.status, now.run] }
    refute File.exist?(destination)
    run_copy(copy)
    assert_equal DATA, File.binread(destination)
  end

  test "a library can say that its files can't be copied" do
    assert_equal [@library], FileCopy.destinations(@video).to_a

    copy = start
    refuse = Library::WebdavBackend.instance_method(:copyable?)
    Library::WebdavBackend.define_method(:copyable?) { false }
    assert_empty FileCopy.destinations(@video)
    run_copy(copy)
    assert_equal %w[paused not_allowed], [copy.status, copy.problem]
  ensure
    Library::WebdavBackend.define_method(:copyable?, refuse) if refuse
  end

  test "a source that is gone pauses it" do
    copy = start
    WebMock.reset!
    stub_request(:any, /dav.test/).to_return(status: 404)
    run_copy(copy)
    assert_equal %w[paused source_gone], [copy.status, copy.problem]
  end

  test "only goes to writable libraries that don't have it" do
    read_only = local_library("read-only", read_only: true)
    Library.clips
    assert_equal [@library], FileCopy.destinations(@video).to_a
    refute_predicate FileCopy.start(@video, read_only), :persisted?

    start
    assert_empty FileCopy.destinations(@video)
    refute_predicate FileCopy.start(@video, @library), :persisted?
  end

  test "a path from a server can't lead out of the library" do
    {"../../etc/x.mp4" => "etc/x.mp4", "/media/a/./b.mp4" => "media/a/b.mp4", "a/.hidden.mp4" => "a/hidden.mp4", "a/.. /b.mp4" => "a/b.mp4"}
      .each { |path, safe| assert_equal safe, FileCopy.safe_path(path) }
  end

  test "goes with its video or library" do
    [@video, @library].each do |record|
      copy = start
      @cut_at = 100
      run_copy(copy)
      assert File.exist?(copy.partial_path)
      record.is_a?(Library) ? record.destroy! : record.media_files.each { |file| record.remove_file(file) }
      refute File.exist?(copy.partial_path)
      @video = Video.create!(title: "Film", path: "movies/film.mkv", library: @remote) if record.is_a?(Video)
    end
  end

  private

  def start = FileCopy.start(@video, @library).tap { |copy| assert_predicate copy, :persisted? }

  def run_copy(copy)
    CopyFileJob.perform_now(copy.id)
    copy.reload if FileCopy.exists?(copy.id)
  end

  def base = @library.backend.absolute_path("")

  def destination = @library.backend.absolute_path("movies/film.mkv")

  def write(path, data)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, data)
  end

  def local_library(name, **options)
    Library.create!(name: name, path: "/#{@dir.relative_path_from(Rails.root)}/#{name}", kind: "local", **options)
      .tap { |library| FileUtils.mkdir_p(library.backend.absolute_path("")) }
  end

  def with_constant(owner, name, value)
    was = owner.const_get(name)
    silence_warnings { owner.const_set(name, value) }
    yield
  ensure
    silence_warnings { owner.const_set(name, was) }
  end

  def without_hard_links(missing)
    link = File.method(:link)
    File.define_singleton_method(:link) { |*| raise Errno::EPERM } if missing
    yield
  ensure
    File.define_singleton_method(:link, link)
  end

  # Samples are small, so a request for more than one is the copy itself
  def serve
    @data = DATA
    url = "#{WEBDAV}movies/film.mkv"
    stub_request(:head, url).to_return { {headers: {"Content-Length" => @data.bytesize.to_s, "ETag" => @etag}} }
    stub_request(:get, url).to_return do |request|
      from, to = request.headers["Range"].match(/\Abytes=(\d+)-(\d+)\z/).captures.map(&:to_i)
      @requests << (from..to)
      body = @data.byteslice(from..to)
      if body.bytesize > FileSampler::SAMPLE_SIZE
        body = body.byteslice(0, @cut_at) if @cut_at
        @during_download&.call
        @after_download&.call
      end
      {status: 206, body: body}
    end
  end
end
