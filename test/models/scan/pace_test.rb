require "test_helper"

class Scan::PaceTest < ActiveSupport::TestCase
  setup { @now = 0 }

  test "says nothing until it has measured enough files for long enough" do
    @pace = Scan::Pace.new(1000)
    read(29, seconds: 2)
    assert_nil @pace.seconds_left

    read(1, seconds: 2)
    assert_equal 970 * 2, @pace.seconds_left

    @pace = Scan::Pace.new(1000)
    read(19, seconds: 10)
    assert_nil @pace.seconds_left
  end

  test "files that are skipped don't make it look quick" do
    @pace = Scan::Pace.new(100)
    read(5000, seconds: 0.1, measured: false)
    assert_nil @pace.seconds_left

    read(40, seconds: 3)
    assert_equal 60 * 3, @pace.seconds_left
  end

  test "follows a change of pace" do
    @pace = Scan::Pace.new(10_000)
    read(600, seconds: 1)
    read(300, seconds: 4)
    assert_in_delta 9100 * 4, @pace.seconds_left, 9100 * 0.3
  end

  test "starts over after getting stuck" do
    @pace = Scan::Pace.new(1000)
    read(100, seconds: 1)
    assert @pace.seconds_left

    read(1, seconds: 600)
    assert_nil @pace.seconds_left
    read(60, seconds: 1)
    assert_equal 839, @pace.seconds_left
  end

  private

  # Files that take so long each, up to the moment the last one ends
  def read(count, seconds:, measured: true)
    count.times do
      @pace.next_file(measured: measured, now: @now)
      @now += seconds
    end
    @pace.next_file(measured: false, now: @now)
  end
end
