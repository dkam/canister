require "test_helper"

class WatchTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(issuer: "https://auth.example.com", subject: "dan", name: "Dan")
    @video = videos(:video)
    @video.update_columns(duration: 1000)
    @watch = @user.watch_of(@video)
  end

  test "carries on from where it stopped, unless that was barely started or as good as finished" do
    {0 => nil, 9 => nil, 10 => 10, 450.5 => 450.5, 899 => 899, 900 => nil, 1000 => nil}.each do |position, expected|
      @watch.reached(position)
      expected ? assert_equal(expected, @watch.resume_at, position) : assert_nil(@watch.resume_at, position)
    end
  end

  test "counts a play once each time it's finished" do
    [100, 890, 905, 950, 1000].each { |position| @watch.reached(position) }
    assert_equal 1, @watch.play_count

    [20, 910].each { |position| @watch.reached(position) }
    assert_equal 2, @watch.play_count
  end

  test "keeps a position when the duration isn't known, and never past the end when it is" do
    @watch.reached(5000)
    assert_equal 1000, @watch.position

    @video.update_columns(duration: nil)
    watch = Watch.find(@watch.id)
    assert_no_difference(-> { watch.play_count }) { watch.reached(5000) }
    assert_equal 5000, watch.resume_at
  end

  test "continue watching has what's part-way through, the latest first" do
    @watch.reached(500)
    [["newer", 600, 300], ["finished", 600, 590], ["glanced at", 600, 3], ["short", 299, 100]].each_with_index do |(name, duration, position), i|
      video = Video.new(path: "#{name}.mp4", title: name, duration: duration)
      video.checksums.build(hash_value: name)
      video.save!
      travel(i.minutes + 1.minute) { @user.watch_of(video).reached(position) }
    end

    assert_equal ["newer", @video.title], @user.watches.to_continue.map { |watch| watch.video.title }
  end

  test "goes with its video or its user" do
    @video.destroy!
    assert_empty Watch.all

    other = Video.new(path: "other.mp4")
    other.checksums.build(hash_value: "other")
    other.save!
    @user.watch_of(other)
    @user.destroy!
    assert_empty Watch.all
  end

  test "linking another sign-in keeps what both had watched" do
    second = Video.new(path: "second.mp4", duration: 1000)
    second.checksums.build(hash_value: "second")
    second.save!

    other = User.create!(issuer: "https://new.example.com", subject: "dan2")
    @watch.update!(position: 100, play_count: 1, last_watched_at: 2.days.ago)
    other.watch_of(@video).update!(position: 300, play_count: 2, last_watched_at: 1.day.ago)
    other.watch_of(second).reached(50)

    @user.link("iss" => "https://new.example.com", "sub" => "dan2")

    assert_equal 2, Watch.count
    assert_equal [300.0, 3], @watch.reload.values_at(:position, :play_count)
    assert_equal 50, @user.watch_of(second).position
  end
end
