require "test_helper"
require "sentry/test_helper"

class SentryInitializerTest < ActionDispatch::IntegrationTest
  include Sentry::TestHelper

  # Random, because a report quotes the source code around each line of the backtrace
  SECRET = SecureRandom.hex

  BrokenJob = Class.new(ApplicationJob) do
    def perform(_video_id) = raise("Couldn't read https://dan:#{SECRET}@files.test/a.mp4")
  end

  teardown do
    Video.singleton_class.remove_method(:find_by) if Video.singleton_methods(false).include?(:find_by)
    if Sentry.initialized?
      teardown_sentry_test
      Sentry.close
    end
    ENV["SENTRY_DSN"] = ""
  end

  test "does nothing without a DSN" do
    load_initializer(dsn: "")

    assert_not Sentry.initialized?
  end

  test "reports an error in a request, without its cookies or parameters" do
    load_initializer

    Video.define_singleton_method(:find_by) { |*| raise "Broken" }
    assert_raises(RuntimeError) { get video_url("some-id", token: SECRET) }

    report = only_report
    assert_equal "Broken", report.dig("exception", "values", 0, "value").delete_suffix(" (RuntimeError)")
    assert_equal Canister::VERSION, report["release"]
    assert_equal "test", report["environment"]
    assert_equal Rails.configuration.x.revision, report.dig("tags", "revision")
    assert_no_match(/#{SECRET}|#{Authentication::COOKIE}/, report.to_json)
  end

  test "reports a failed job with its arguments, and hides the password in an address" do
    load_initializer

    assert_raises(RuntimeError) { BrokenJob.perform_now("some-id") }

    report = only_report
    assert_equal ["some-id"], report.dig("extra", "arguments")
    assert_includes report.dig("exception", "values", 0, "value"), "https://[FILTERED]@files.test/a.mp4"
    assert_no_match(SECRET, report.to_json)
  end

  private

  def load_initializer(dsn: Sentry::TestHelper::DUMMY_DSN)
    ENV["SENTRY_DSN"] = dsn
    load Rails.root.join("config/initializers/sentry.rb")
    setup_sentry_test if Sentry.initialized?
  end

  def only_report
    assert_equal 1, sentry_events.size
    JSON.parse(sentry_events.first.to_h.to_json)
  end
end
