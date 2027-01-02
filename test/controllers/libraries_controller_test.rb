require "test_helper"

class LibrariesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @library = Library.create!(name: "Test Library", path: "/videos", kind: "local")
  end

  test "GET index" do
    get libraries_path
    assert_response :success
    assert_select "table"
    assert_select "a", text: "Test Library"
  end

  test "GET index with no libraries shows empty state" do
    Library.destroy_all
    get libraries_path
    assert_response :success
    assert_select "a", text: "Create your first library"
  end

  test "GET show" do
    get library_path(@library)
    assert_response :success
    assert_select "h2", text: @library.name
    assert_select "nav[aria-label=Settings] a[aria-current=true]", text: "Libraries"
    assert_select "form[action=?]", scan_library_path(@library)
    assert_select "input[name=_method][value=delete]", count: 0
  end

  test "GET show links its counts to the filtered pages, once there is something to see" do
    get library_path(@library)
    assert_select "a[href=?]", videos_path(library_id: @library.id), count: 0

    videos(:video).update!(library: @library)
    get library_path(@library)
    assert_select "a[href=?]", videos_path(library_id: @library.id), text: /1\s*Browse video/
    assert_select "a[href=?]", images_path(library_id: @library.id), count: 0
  end

  test "GET show doesn't offer to scan a kind that can't be" do
    @library.update!(kind: "plex")
    get library_path(@library)
    assert_response :success
    assert_select "form[action=?]", scan_library_path(@library), count: 0
  end

  test "says that a library's jobs are paused, and why" do
    @library.update_columns(jobs_paused_at: 10.minutes.ago, jobs_paused_reason: "empty")
    2.times { SolidQueue::Job.enqueue(GenerateSpriteJob.new("x").set(queue: JobQueue.waiting_queue("long", @library.id))) }

    [library_path(@library), jobs_path].each do |path|
      get path
      assert_select "p", /2 jobs are paused, because its folder is empty.*This started 10 minutes ago/m
    end
    assert_select "p", /0 pending · 2 paused · 0 running/

    get libraries_path
    assert_select "td p", "Jobs paused"
  end

  test "doesn't call an empty folder available while jobs wait for it" do
    folder = Dir.mktmpdir("empty", Rails.root.join("tmp"))
    @library.update_columns(path: folder, jobs_paused_at: Time.current, jobs_paused_reason: "empty")
    [library_path(@library), libraries_path].each do |path|
      get path
      assert_match "Not connected", response.body
    end
  ensure
    FileUtils.rm_rf(folder)
  end

  test "GET new" do
    get new_library_path
    assert_response :success
    assert_select "form"
  end

  test "POST create with valid params" do
    assert_difference("Library.count") do
      post libraries_path, params: { library: { name: "New Lib", path: "/new", kind: "local" } }
    end
    assert_redirected_to library_path(Library.last)
    follow_redirect!
    assert_select "div", /Library created. Scan queued./
  end

  test "POST create with invalid params renders form" do
    assert_no_difference("Library.count") do
      post libraries_path, params: { library: { name: "", path: "", kind: "local" } }
    end
    assert_response :unprocessable_entity
  end

  test "GET edit" do
    get edit_library_path(@library)
    assert_response :success
    assert_select "form"
    assert_select "form[action=?] input[name=_method][value=delete]", library_path(@library)
  end

  test "PATCH update with valid params" do
    patch library_path(@library), params: { library: { name: "Renamed" } }
    assert_redirected_to library_path(@library)
    assert_equal "Renamed", @library.reload.name
  end

  test "PATCH update with blank password preserves existing password" do
    @library.update!(password: "secret")
    patch library_path(@library), params: { library: { name: "Same", password: "" } }
    assert_redirected_to library_path(@library)
    assert_equal "secret", @library.reload.password
  end

  test "PATCH update with new password changes it" do
    @library.update!(password: "old")
    patch library_path(@library), params: { library: { password: "new" } }
    assert_redirected_to library_path(@library)
    assert_equal "new", @library.reload.password
  end

  test "PATCH update saves S3 settings" do
    patch library_path(@library), params: {library: {path: "s3://media/tv", kind: "s3", endpoint: "http://minio.test:9000", region: "garage"}}
    assert_redirected_to library_path(@library)
    assert_equal ["http://minio.test:9000", "garage"], @library.reload.values_at(:endpoint, :region)
  end

  test "direct links to a bucket are off until the box is ticked" do
    @library.update!(path: "s3://media", kind: "s3")
    get edit_library_path(@library)
    assert_select "input[type=checkbox][name='library[direct_links]']:not([checked])"
    get library_path(@library)
    assert_select "dt:contains('Browsers load files from') + dd", "Canister"

    patch library_path(@library), params: {library: {direct_links: "1"}}
    assert_redirected_to library_path(@library)
    assert @library.reload.direct_links?
    follow_redirect!
    assert_select "dt:contains('Browsers load files from') + dd", "The bucket"

    get edit_library_path(@library)
    assert_select "input[type=checkbox][name='library[direct_links]'][checked]"
  end

  test "PATCH update stores the bucket and folder as the path" do
    patch library_path(@library), params: {library: {kind: "s3", bucket: "media", folder: "Films"}}
    assert_redirected_to library_path(@library)
    assert_equal "s3://media/Films", @library.reload.path

    patch library_path(@library), params: {library: {bucket: "media", folder: ""}}
    assert_equal "s3://media", @library.reload.path
  end

  test "POST create without a bucket renders the form" do
    assert_no_difference("Library.count") do
      post libraries_path, params: {library: {name: "S3", kind: "s3", endpoint: "http://minio.test:9000", bucket: "", folder: "Films"}}
    end
    assert_response :unprocessable_entity
    assert_select "li", text: "Bucket can't be blank"
    assert_select "input[name='library[folder]'][value='Films']"
  end

  test "a server's address in the bucket comes back the same however often it is saved" do
    fields = {"bucket" => "https://minio.test/media/Films", "folder" => ""}

    2.times do
      post libraries_path, params: {library: {name: "S3", kind: "s3", **fields}}
      assert_response :unprocessable_entity
      fields = %w[bucket folder].index_with { |name| css_select("input[name='library[#{name}]']").first["value"] }
      assert_equal({"bucket" => "https://minio.test", "folder" => "media/Films"}, fields)
    end
  end

  test "the form submits a path, or a bucket and folder, but never both" do
    get edit_library_path(@library)
    assert_select "fieldset:not([disabled]):not([hidden]) input[name='library[path]'][value='/videos']"
    assert_select "fieldset[disabled][hidden] input[name='library[bucket]']"

    @library.update!(path: "s3://media/Films", kind: "s3")
    get edit_library_path(@library)
    assert_select "fieldset[disabled][hidden] input[name='library[path]']:not([value])"
    assert_select "fieldset:not([disabled]):not([hidden])" do
      assert_select "input[name='library[bucket]'][value='media']"
      assert_select "input[name='library[folder]'][value='Films']"
    end
  end

  test "DELETE destroy hides the library at once and removes it in a job" do
    delete library_path(@library)
    assert_redirected_to libraries_path
    assert_not_includes Library.visible, @library

    assert_difference("Library.count", -1) { perform_enqueued_jobs(only: DestroyLibraryJob) }
  end

  test "DELETE destroy removes a library saved before its bucket was checked" do
    @library.assign_attributes(kind: "s3", path: "s3://127.0.0.1:8083")
    @library.save!(validate: false)

    delete library_path(@library)
    assert_redirected_to libraries_path
    assert_not_includes Library.visible, @library

    assert_difference("Library.count", -1) { perform_enqueued_jobs(only: DestroyLibraryJob) }
  end

  test "DELETE destroy removes the library's videos" do
    video = Video.new(path: "test/video.mp4", library: @library)
    video.checksums.build(checksum_type: :opensubtitles, hash_value: "abc123")
    video.save!
    perform_enqueued_jobs(only: DestroyLibraryJob) { delete library_path(@library) }
    assert_not Video.exists?(video.id)
  end

  test "POST scan enqueues job" do
    assert_enqueued_with(job: ScanJob, args: ->(args) { args.first == @library.id }) do
      post scan_library_path(@library)
    end
    assert_redirected_to library_path(@library)
  end

  test "shows how far a scan has got, with a Stop button" do
    scan = scanning(done: 28, total: 412)

    [library_path(@library), libraries_path, jobs_path].each do |page|
      get page
      assert_select "##{ActionView::RecordIdentifier.dom_id(scan)}", /Scanning: 28 of 412/
      assert_select "form[action='#{scan_library_path(@library)}'] button", "Stop"
    end
    get library_path(@library)
    assert_select "button", text: "Scan", count: 0
  end

  test "shows about how long a scan has left, unless it has stalled" do
    scan = scanning(done: 28, total: 412, seconds_left: 1130)
    [library_path(@library), libraries_path, jobs_path].each do |page|
      get page
      assert_select ".scan-time-left", "· about 20 min left"
    end

    scan.update_columns(updated_at: 2.minutes.ago)
    get library_path(@library)
    assert_select "p", /Scanning: 28 of 412/
    assert_select ".scan-time-left", count: 0
  end

  test "DELETE scan stops it" do
    scan = scanning(done: 28, total: 412)
    delete scan_library_path(@library)
    assert scan.reload.stopped?

    follow_redirect!
    assert_select "p", /stopped .* after 28 of 412 files/
    assert_select "button", "Scan"
  end

  test "DELETE scan does nothing when there's no scan" do
    delete scan_library_path(@library)
    assert_redirected_to library_path(@library)
  end

  test "says when the folder isn't there, and when a scan found nothing" do
    library = Library.create!(name: "Movies", path: "/tmp/not-there", kind: "local")
    get library_path(library)
    assert_select "p", /can’t find the folder #{Rails.root}\/tmp\/not-there/

    FileUtils.mkdir_p(Rails.root.join("tmp/not-there"))
    File.write(Rails.root.join("tmp/not-there/film.iso"), "x")
    ScanJob.perform_now(library.id, library.scan.id)
    get library_path(library)
    assert_select "p", text: /can’t find/, count: 0
    assert_select "p", /found no videos or images\. There are files, such as “film\.iso”/
  ensure
    FileUtils.rm_rf(Rails.root.join("tmp/not-there"))
  end

  def scanning(**progress)
    scan = @library.scan
    scan.update!(status: "running", **progress)
    SolidQueue::Job.create!(queue_name: "default", class_name: "ScanJob", arguments: {}, active_job_id: scan.active_job_id)
    scan
  end

  test "chooses where clips go, among libraries that can take them" do
    Library.create!(name: "Bucket", path: "s3://films", kind: "s3", read_only: true)
    other = Library.create!(name: "Other", path: "/other", kind: "local")
    get edit_library_path(@library)
    assert_equal ["The Clips library", "This library, in its clips folder", "Other, in its clips folder"],
      css_select("#library_clips_library_id option").map(&:text)

    patch library_path(@library), params: {library: {clips_library_id: other.id}}
    assert_equal other, @library.reload.clips_destination

    patch library_path(@library), params: {library: {clips_library_id: ""}}
    assert_equal Library.clips, @library.reload.clips_destination

    patch library_path(@library), params: {library: {clips_library_id: Library.find_by(name: "Bucket").id}}
    assert_response :unprocessable_entity
  end

  test "deleting the library clips went to sends them to Clips again" do
    other = Library.create!(name: "Other", path: "/other", kind: "local")
    @library.update!(clips_library: other)
    other.destroy!
    assert_equal Library.clips, @library.reload.clips_destination
  end

  # Made by hand before a Jellyfin library needed a server
  test "a Jellyfin library with no server can be seen, scanned and deleted" do
    library = Library.new(name: "By hand", kind: "jellyfin", path: "http://jellyfin.example:8096")
    library.save!(validate: false)
    video = Video.create!(title: "Orphan", path: "orphan.mp4", library: library)

    get libraries_path
    assert_response :success
    assert_select "td", text: "No server"
    assert_select "td", text: library.path

    get library_path(library)
    assert_response :success
    assert_select "a[href=?]", new_jellyfin_server_path, text: "Add the server"
    assert_select "form[action=?]", scan_library_path(library), count: 0

    get edit_library_path(library)
    assert_response :success
    get video_path(video)
    assert_response :success
    get stream_video_path(video)
    assert_response :not_found

    assert_nothing_raised { ScanService.run }
    assert_equal :unknown, library.backend.file_status(video.path)

    perform_enqueued_jobs(only: DestroyLibraryJob) { delete library_path(library) }
    assert_redirected_to libraries_path
    assert_not Library.exists?(library.id)
  end
end
