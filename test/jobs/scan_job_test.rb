require "test_helper"

class ScanJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @dir = Pathname.new(Dir.mktmpdir("scan", Rails.root.join("tmp")))
    @library = Library.create!(name: "Films", path: @dir.relative_path_from(Rails.root).to_s, kind: "local")
    5.times { |n| File.binwrite(@dir.join("#{n}.mp4"), n.to_s * 100) }
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "counts every file" do
    scan = @library.scan
    perform(scan)

    assert_equal ["finished", 5, 5], scan.reload.values_at(:status, :total, :done)
    assert_equal 5, @library.videos.count
  end

  test "stops between files, keeping what it found and that video's pictures" do
    scan = @library.scan
    stop_after(2) { perform(scan) }

    assert_equal ["stopped", 5, 2], scan.reload.values_at(:status, :total, :done)
    assert_equal 2, @library.videos.count
    assert_enqueued_jobs 2, only: GenerateScreenshotJob
  end

  test "notices a stop from another process when nothing has cleared the query cache" do
    scan = @library.scan
    scan.claim
    ActiveRecord::Base.cache do
      assert scan.continue?(1)
      # Behind the cache's back, as another process would
      Scan.connection.raw_connection.execute("UPDATE scans SET status = 'stopped'")
      assert_not scan.continue?(2)
    end
  end

  test "stays stopped when its job runs again after a restart" do
    scan = @library.scan
    stop_after(2) { perform(scan) }

    assert_no_difference("Video.count") { perform(scan) }
    assert scan.reload.stopped?
  end

  test "starts again when its job was cut off by a restart" do
    scan = @library.scan
    scan.claim
    scan.listed(5)
    perform(Scan.find(scan.id))

    assert_equal ["finished", 5], scan.reload.values_at(:status, :done)
  end

  test "only the files it doesn't know yet count towards the time left" do
    paces = []
    original = Scan::Pace.method(:new)
    Scan::Pace.define_singleton_method(:new) { |left| original.call(left).tap { |pace| paces << [left, pace] } }

    perform(@library.scan)
    2.times { |n| File.binwrite(@dir.join("new#{n}.mp4"), "new#{n}" * 50) }
    perform(@library.reload.scan)
    perform(@library.reload.scan)

    # With nothing new, they all count
    assert_equal [5, 2, 7], paces.map(&:first)
  ensure
    Scan::Pace.singleton_class.remove_method(:new)
  end

  test "a scan that starts again forgets the time it had left" do
    scan = @library.scan
    scan.update!(status: "running", seconds_left: 600)
    assert_equal 600, scan.time_left

    scan.claim
    assert_nil scan.time_left
  end

  test "a scan stopped before it starts reads nothing" do
    scan = @library.scan
    @library.latest_scan.stop
    perform(scan)

    assert scan.reload.stopped?
    assert_equal 0, @library.videos.count
  end

  test "the next scan carries on, and a job left from the stopped one does nothing" do
    old = @library.scan
    old.stop
    scan = @library.reload.scan

    perform(old)
    assert_equal 0, @library.videos.count

    perform(scan)
    assert_equal 5, @library.videos.count
  end

  test "neither a stopped scan nor a cleanup after it removes the files it didn't get to" do
    perform(@library.scan)
    scan = @library.reload.scan
    stop_after(1) { perform(scan) }
    assert scan.reload.stopped?

    assert_no_difference(["Video.count", "MediaFile.count"]) { CleanService.new.start }
  end

  test "is only queued once while it's waiting" do
    scan = @library.scan
    SolidQueue::Job.create!(queue_name: "default", class_name: "ScanJob", arguments: {}, active_job_id: scan.active_job_id)

    assert_no_enqueued_jobs(only: ScanJob) { assert_equal scan, @library.scan }
  end

  test "can be started again if its job has gone from the queue" do
    scan = @library.scan
    assert scan.interrupted?
    assert_not_equal scan, @library.scan
  end

  test "a failed scan says so, and can be retried" do
    scan = @library.scan
    failing = ->(*) { raise "no" }
    Library::LocalBackend.alias_method :real_list_files, :list_files
    Library::LocalBackend.define_method(:list_files, &failing)
    assert_raises(RuntimeError) { perform(scan) }
    assert scan.reload.failed?
    Library::LocalBackend.alias_method :list_files, :real_list_files

    perform(scan)
    assert scan.reload.finished?
  ensure
    Library::LocalBackend.alias_method :list_files, :real_list_files
    Library::LocalBackend.remove_method :real_list_files
  end

  test "a scan queued by an older version is queued again, so that it can be stopped" do
    assert_enqueued_with(job: ScanJob) { ScanJob.perform_now(@library.id) }
    assert @library.latest_scan.waiting?
  end

  test "deleting the library stops its scan" do
    scan = @library.scan
    @library.reload.destroy_async!
    assert scan.reload.stopped?

    perform_enqueued_jobs(only: DestroyLibraryJob)
    assert_not Scan.exists?(scan.id)
  end

  private

  def perform(scan) = ScanJob.perform_now(@library.id, scan.id)

  # Stops the scan while it's adding its nth video
  def stop_after(count)
    seen = 0
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |event|
      next unless event.payload[:sql].include?('FROM "scans"') && event.payload[:name] == "Scan Exists?"

      seen += 1
      Scan.where(library_id: @library.id).update_all(status: "stopped") if seen == count
    end
    yield
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end
end
