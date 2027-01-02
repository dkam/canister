require "test_helper"

class NavigationTest < ActionDispatch::IntegrationTest
  test "the menu button opens the links in the header" do
    get tags_path

    assert_select "nav button[popovertarget=nav-links][aria-label=Menu]"
    assert_select "nav #nav-links[popover]" do
      assert_select "a", 11
      assert_select "a[aria-current=page]", text: "Tags"
    end
  end

  test "the jobs badge keeps how many are running apart, so a phone can leave it out" do
    worker = SolidQueue::Process.create!(kind: "Worker", pid: 1, name: "test", last_heartbeat_at: Time.current)
    2.times { SolidQueue::Job.enqueue(ScanJob.new("missing")) }
    SolidQueue::ReadyExecution.claim("*", 1, worker.id)
    get tags_path

    assert_select "[data-queue-status-target=count]", text: "2 jobs · 1 running"
    assert_select "[data-queue-status-target=jobs]", text: "2 jobs"
    assert_select "[data-queue-status-target=running].max-sm\\:hidden", text: "· 1 running"
  end

  test "the theme menu offers light, dark and auto, and starts on auto" do
    get tags_path

    assert_select "nav button[popovertarget=theme-menu]"
    assert_equal %w[Light Dark Auto], css_select("#theme-menu button").map { |choice| choice.text.strip }
    assert_select "#theme-menu button[aria-pressed=true]", "Auto"
  end
end
