require "test_helper"

class TransferTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(issuer: "https://auth.example.com", subject: "dan", name: "Dan")
    @phone = Transfer::Viewer.new(key: "device:1", name: "Streamyfin on Phone", user: @user)
    @video = videos(:video)
    freeze_time
  end

  def start(kind = :download, viewer: @phone, size: 1000, from: 0, **options)
    Transfer.start(video: @video, viewer: viewer, kind: kind, size: size, from: from, **options)
  end

  test "measures how fast it goes, and guesses how long is left" do
    transfer = start
    travel 2.seconds
    transfer.sent(100, position: 100)
    assert_nil transfer.current_rate, "too soon to say"
    travel 3.seconds
    transfer.sent(100, position: 200)
    assert_equal [40.0, 20, 20, :sending], [transfer.current_rate, transfer.seconds_left, transfer.percent, transfer.state]

    travel 5.seconds
    transfer.sent(25, position: 225)
    assert_equal 5.0, transfer.current_rate, "goes by the last few seconds"
  end

  test "a download is one transfer, however often it's cut off" do
    transfer = start
    transfer.sent(400, position: 400, ended: false)
    assert_equal :cut_off, transfer.state

    travel 1.day
    again = start(from: 400)
    assert_equal [transfer.id, :sending, nil], [again.id, again.state, again.current_rate]
    again.sent(600, position: 1000, ended: true)
    assert_equal [:finished, 1000, 100], [again.state, again.bytes_sent, again.percent]

    assert_not_equal transfer.id, start.id, "downloading it again is another"
  end

  test "an old request that notices late doesn't undo the new one" do
    old = start
    old.sent(400, position: 400)
    new = start(from: 380)
    new.sent(20, position: 400)
    old.sent(50, position: 450, ended: false)
    assert_equal [:sending, 400, 470], [new.reload.state, new.position, new.bytes_sent]
  end

  test "a download that goes quiet is stalled, and then given up on" do
    transfer = start
    travel 1.minute
    assert_equal :stalled, transfer.state
    travel 5.minutes
    assert_equal :cut_off, transfer.state
  end

  test "a video deleted while it's being sent stops nothing" do
    transfer = start
    @video.destroy!
    assert_nothing_raised { transfer.sent(10, position: 10) }
    assert_nil start
  end

  test "forgets them after a week" do
    old = start
    travel 8.days
    start(:stream)
    assert_not Transfer.exists?(old.id)
  end

  test "a stream goes by where its user says they are" do
    tv = Transfer::Viewer.new(key: "device:2", name: "Rivulet on TV", user: @user)
    phone = start(:stream)
    travel 10.minutes
    start(:stream, viewer: tv)
    travel 1.minute
    assert_empty Activity.new.current

    @user.watch_of(@video).reached(75)
    playing = Activity.new.current.sole
    assert_equal ["Rivulet on TV", :playing, 75.0], [playing.client, playing.state, playing.watch.position]
    assert_equal :ended, phone.reload.state
  end

  test "downloads stay in the list, and streams don't" do
    start(:stream)
    done = start
    done.sent(1000, position: 1000, ended: true)
    travel 1.hour
    activity = Activity.new
    assert_equal [[], [done]], [activity.current, activity.earlier_downloads]
  end

  test "a meter passes on every byte, and says so if the device goes away" do
    transfer = start(size: 6)
    received = []
    Transfer::Meter.new(%w[ab cd ef], transfer, from: 0).each { |chunk| received << chunk }
    assert_equal ["abcdef", :finished], [received.join, transfer.state]

    transfer = start(size: 6)
    assert_raises(IOError) do
      Transfer::Meter.new(%w[ab cd ef], transfer, from: 0).each { |chunk| raise IOError if chunk == "ef" }
    end
    assert_equal [:cut_off, 4, 66], [transfer.state, transfer.position, transfer.percent]
  end

  test "names a browser by what it says about itself" do
    {
      "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Mobile/15E148 Safari/604.1" => "Safari on iPhone",
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Edg/140.0.0.0" => "Edge on Windows",
      "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0" => "Firefox on Linux",
      "VLC/3.0.20 LibVLC/3.0.20" => "VLC",
      nil => "Unknown app"
    }.each { |agent, name| assert_equal name, Transfer::Viewer.app_name(agent) }
  end
end
