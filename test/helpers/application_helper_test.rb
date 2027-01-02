require "test_helper"

class ApplicationHelperTest < ActionView::TestCase
  test "a scan's time left is rounded more the longer it is" do
    {
      20 => "less than a minute left", 61 => "about 2 min left", 540 => "about 9 min left",
      22 * 60 => "about 20 min left", 58 * 60 => "about 1 hr left", 95 * 60 => "about 1 hr 30 min left",
      177 * 60 => "about 3 hr left", 400 * 60 => "about 7 hr left"
    }.each do |seconds, text|
      assert_equal text, scan_time_left(Scan.new(status: "running", seconds_left: seconds, updated_at: Time.current))
    end
  end
end
