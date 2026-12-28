require "test_helper"

# Persisted reachability probing with asymmetric backoff (Library::Backend).
class Library::ReachabilityTest < ActiveSupport::TestCaseWithoutFixtures
  teardown { Library.where("path LIKE ?", "%reach-test%").delete_all }

  # Builds a persisted http library whose probe returns +probe_result+ and
  # counts its invocations via @probe_calls (a local closure, so the count is
  # tracked regardless of the receiver at call time).
  def http_library(host, probe_result)
    library = Library.create!(name: host, path: "http://#{host}.reach-test:8080", kind: "http")
    calls = {n: 0}
    library.backend.define_singleton_method(:probe) do
      calls[:n] += 1
      probe_result
    end
    @probe_calls = calls
    library
  end

  test "a reachable backend is persisted and cached within the TTL" do
    library = http_library("up", true)

    assert library.backend.available?
    assert_equal 1, @probe_calls[:n]
    assert library.reachability_reachable?
    refute_nil library.reachability_checked_at

    assert library.backend.available?
    assert_equal 1, @probe_calls[:n], "should not re-probe within the reachable TTL"
  end

  test "an unreachable backend is persisted and backed off" do
    library = http_library("down", false)

    refute library.backend.available?
    assert_equal 1, @probe_calls[:n]
    assert library.reachability_unreachable?

    refute library.backend.available?
    assert_equal 1, @probe_calls[:n], "should not re-probe within the unreachable backoff window"
  end

  test "an unreachable backend is re-probed after the backoff window" do
    library = http_library("recover", false)
    refute library.backend.available?

    library.update_columns(
      reachability_checked_at: (Library::Backend::UNREACHABLE_TTL + 1).seconds.ago
    )

    refute library.backend.available?
    assert_equal 2, @probe_calls[:n], "should re-probe once the backoff window lapses"
  end

  test "changing the path clears the cached reachability" do
    library = http_library("mover", true)
    library.backend.available?
    assert library.reload.reachability_reachable?

    library.update!(path: "http://mover2.reach-test:8080")

    assert library.reachability_unknown?
    assert_nil library.reachability_checked_at
  end

  test "an unsaved library probes without writing a status" do
    library = Library.new(name: "draft", path: "http://draft.reach-test:8080", kind: "http")
    library.backend.define_singleton_method(:probe) { true }

    assert library.backend.available?
    assert library.reachability_unknown?, "an unpersisted record must not be written to"
  end

  test "a local backend is always available and never probed" do
    library = Library.create!(name: "local", path: "/reach-test/videos", kind: "local")
    library.backend.define_singleton_method(:probe) { flunk "local backend must not probe" }

    assert library.backend.available?
    assert library.reachability_unknown?
  end
end
