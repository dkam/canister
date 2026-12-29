require "test_helper"

class Library::LocalBackendTest < ActiveSupport::TestCase
  setup do
    @dir = Pathname.new(Dir.mktmpdir("local", Rails.root.join("tmp")))
    @library = Library.create!(name: "Films", path: "/#{@dir.relative_path_from(Rails.root)}/films", kind: "local")
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "takes the full path of a folder inside the app's as well" do
    write("films/a.mp4")
    ["/#{@dir.relative_path_from(Rails.root)}/films", "#{@dir}/films", "#{@dir}/films/"].each do |path|
      assert_equal ["a.mp4"], Library.new(kind: "local", path: path).backend.list_files(extensions: %w[mp4]), path
    end
  end

  test "a path can't leave the app's folder by starting like it" do
    assert_equal "#{Rails.root}#{Rails.root}-other/", Library.new(kind: "local", path: "#{Rails.root}-other").backend.absolute_path("")
  end

  test "lists a folder with brackets in its name" do
    write("TV [HD] {x}/a.mp4")
    @library.update!(path: "#{@dir}/TV [HD] {x}")
    assert_equal ["a.mp4"], list
  end

  test "says why the folder can't be read" do
    assert_equal :missing, backend.folder_problem
    assert_equal [:unreachable, "Folder not found"], @library.reachability_summary

    File.symlink("/nowhere", @dir.join("films"))
    assert_equal :broken_link, backend.folder_problem

    File.delete(@dir.join("films"))
    write("films")
    assert_equal :not_folder, backend.folder_problem

    File.delete(@dir.join("films"))
    write("films/a.mp4")
    assert_nil backend.folder_problem
    assert_equal [:available, "Available"], @library.reachability_summary

    closed("films") do
      assert_equal :unreadable, backend.folder_problem
      assert_equal [:unreachable, "Can’t open folder"], @library.reachability_summary
      assert_empty list
    end
  end

  test "says why there was nothing to find" do
    FileUtils.mkdir_p(@dir.join("films/new"))
    assert_equal [:empty], backend.nothing_found_reason

    write("films/new/notes.txt")
    assert_equal [:unsupported, "new/notes.txt"], backend.nothing_found_reason
    closed("films/new") { assert_equal [:unreadable, "new"], backend.nothing_found_reason }

    write("elsewhere/a.mp4")
    File.symlink("../elsewhere", @dir.join("films/link"))
    assert_empty list
    assert_equal [:linked, "link"], backend.nothing_found_reason
  end

  test "a file is only missing if its folder could be looked in" do
    write("films/other.mp4")
    assert_equal :missing, backend.file_status("gone.mp4")
    assert_equal :missing, backend.file_status("gone/a.mp4")

    File.symlink("/nowhere", @dir.join("films/link.mp4"))
    assert_equal :unknown, backend.file_status("link.mp4")

    original = File.method(:stat)
    File.define_singleton_method(:stat) { |*| raise Errno::EACCES }
    assert_equal :unknown, backend.file_status("other.mp4")
  ensure
    File.define_singleton_method(:stat, original) if original
  end

  test "the Clips library isn't a problem before its first clip" do
    clips = Library.clips.backend
    clips.define_singleton_method(:folder_problem) { :missing }
    assert_equal :available, clips.status
  end

  test "cleanup keeps everything when a scan found no files" do
    write("films/a.mp4")
    ScanService.run(library_id: @library.id)
    FileUtils.mv(@dir.join("films"), @dir.join("away"))
    scan = @library.scan
    ScanJob.perform_now(@library.id, scan.id)

    assert_equal ["finished", 0], scan.reload.values_at(:status, :total)
    assert_no_difference("Video.count") { CleanService.new.start }
  end

  private

  def backend = @library.reload.backend

  def list = backend.list_files(extensions: %w[mp4])

  def write(path)
    FileUtils.mkdir_p(@dir.join(path).dirname)
    File.write(@dir.join(path), path)
  end

  # Permissions don't stop root, which is who runs the tests in some places
  def closed(folder)
    path = @dir.join(folder).to_s
    original = File.method(:readable?)
    File.define_singleton_method(:readable?) { |name| name.to_s != path && original.call(name) }
    yield
  ensure
    File.define_singleton_method(:readable?, original)
  end
end
