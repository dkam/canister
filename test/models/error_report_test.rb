require "test_helper"

class ErrorReportTest < ActiveSupport::TestCase
  BrokenJob = Class.new(ApplicationJob) do
    def self.name = "BrokenJob"
    def perform(_video_id) = raise("Couldn't read https://dan:secret@files.test/a.mp4")
  end

  test "a failed job is recorded once, with its video and how often" do
    video = videos(:video)
    # The worker wraps each job like this
    2.times { assert_raises(RuntimeError) { Rails.error.record { BrokenJob.perform_now(video.id) } } }

    report = ErrorReport.sole
    assert_equal ["BrokenJob", video, 2], [report.source, report.media_item, report.occurrences]
    assert_equal "Couldn't read https://[FILTERED]@files.test/a.mp4", report.message
    assert_match(/\Atest\/models\/error_report_test\.rb:\d+/, report.location)
  end

  test "leaves out pages that weren't found" do
    Rails.error.report(ActiveRecord::RecordNotFound.new("no"))
    assert_empty ErrorReport.all
  end

  test "never causes an error of its own" do
    ErrorReport.define_singleton_method(:create_with) { |*| raise "database is locked" }
    assert_nothing_raised { Rails.error.report(RuntimeError.new("no")) }
  ensure
    ErrorReport.singleton_class.remove_method(:create_with)
  end

  test "keeps only the latest" do
    old = ErrorReport.create!(fingerprint: "old", error_class: "Old", last_seen_at: 1.day.ago)
    ErrorReport.transaction do
      (1...ErrorReport::KEEP).each { |i| ErrorReport.create!(fingerprint: i.to_s, error_class: "E", last_seen_at: Time.current) }
    end
    Rails.error.report(RuntimeError.new("new"))
    assert_not ErrorReport.exists?(old.id)
    assert_equal ErrorReport::KEEP, ErrorReport.count
  end
end
