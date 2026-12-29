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
    ENV.delete("SENTRY_TRACES_SAMPLE_RATE")
  end

  test "does nothing without a DSN" do
    load_initializer(dsn: "")

    assert_not Sentry.initialized?
  end

  # The other tests load the initializer into an app that has already started, so
  # they can't tell if it stops one from starting.
  test "the app starts with a DSN" do
    env = {"SENTRY_DSN" => "http://key@127.0.0.1:9/canister", "RAILS_ENV" => "test"}
    output, status = Open3.capture2e(env, "bin/rails", "runner", "puts Sentry.configuration.traces_sampler.class", chdir: Rails.root.to_s)

    assert status.success?, output
    assert_match(/^Proc$/, output)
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

  test "times a page, without its cookies or parameters" do
    load_initializer

    get studios_url(token: SECRET)

    timing = only_report("transaction")
    assert_nil timing["breadcrumbs"]
    assert_no_match(/#{SECRET}|#{Authentication::COOKIE}/, timing.to_json)
  end

  test "times nothing, but still reports errors, when the share is 0" do
    ENV["SENTRY_TRACES_SAMPLE_RATE"] = "0"
    load_initializer

    get studios_url
    assert_empty sentry_events

    assert_raises(RuntimeError) { BrokenJob.perform_now("some-id") }
    assert only_report("event")
  end

  test "sends no trace headers, and doesn't tie a job to the trace that queued it" do
    load_initializer

    assert_not Sentry.configuration.propagate_traces
    assert_not Sentry.configuration.rails.active_job_propagate_traces
  end

  private

  def load_initializer(dsn: Sentry::TestHelper::DUMMY_DSN)
    ENV["SENTRY_DSN"] = dsn
    load Rails.root.join("config/initializers/sentry.rb")
    setup_sentry_test if Sentry.initialized?
  end

  # What fails is timed too, so there can be one of each type
  def only_report(type = "event")
    reports = sentry_events.map { |event| JSON.parse(event.to_h.to_json) }.select { |report| report["type"] == type }
    assert_equal 1, reports.size
    reports.first
  end
end
