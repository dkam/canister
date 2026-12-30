require "test_helper"

class MediaControllerTest < ActionDispatch::IntegrationTest
  setup do
    MediaItem.destroy_all
    @video = create(Video, "cat film.mp4", created_at: 3.days.ago, rating: 80)
    @gif = create(Image, "cat.gif", animated: true, created_at: 2.days.ago, rating: 40)
    @image = create(Image, "dog.png", created_at: 1.day.ago)
    @video.people << people(:person)
  end

  test "shows everything together, newest first, as the home page" do
    [root_path, media_path].each do |path|
      get path
      assert_response :success
      assert_equal [@image, @gif, @video], shown
    end
  end

  test "filters, searches and sorts across types" do
    @video.add_tag("cats")
    @gif.add_tag("cats")
    cats = Tag.find_by!(name: "cats").id

    {
      {media_type: "video"} => [@video],
      {media_type: "gif"} => [@gif],
      {media_type: "image"} => [@image],
      {media_type: "nonsense"} => [],
      {q: "cat"} => [@gif, @video],
      {q: "cat", media_type: "gif"} => [@gif],
      {tags: [cats]} => [@gif, @video],
      {untagged: "1"} => [@image],
      {filter_people: [people(:person).id]} => [@video],
      {rating: 40} => [@gif, @video],
      {rating: 60} => [@video],
      {sort: "path", direction: "asc"} => [@video, @gif, @image]
    }.each do |params, expected|
      get media_path(params)
      assert_equal expected, shown, params.inspect
    end
  end

  test "sorts by the name on the card, whether it's a title or a file name" do
    MediaItem.destroy_all
    named = {
      "films/zebra.mkv" => "alien", "a.dir/Alien.3.mkv" => nil, "z/Alien 2.mkv" => "", "Brazil" => nil,
      "a/casablanca.mkv" => nil, "Dune.mkv" => nil, "b/Dune 2.mkv" => nil, ".hidden" => nil,
      "A.Few.Good.Men.1992.1080p.mkv" => nil, "A Man Escaped (1956) (1080p x265).mkv" => nil
    }
    videos = named.map { |path, title| create(Video, path, title: title) }
    expected = videos.sort_by { |video| video.display_title.downcase }
    assert_equal [".hidden", "A Few Good Men (1992)", "A Man Escaped (1956)", "alien", "Alien 2", "Alien.3", "Brazil", "casablanca", "Dune", "Dune 2"], expected.map(&:display_title)

    [media_path(sort: "title", direction: "asc"), videos_path(sort: "title", direction: "asc")].each do |path|
      get path
      names = css_select("h3").map { |heading| heading.text.strip } & expected.map(&:display_title)
      assert_equal expected.map(&:display_title), names, path
    end
    get media_path(sort: "title", direction: "desc")
    assert_equal expected.reverse, shown

    ["b.png", "A.png", "c.png"].each { |path| create(Image, path) }
    get images_path(sort: "title", direction: "asc")
    assert_equal %w[A b c], css_select("#images h3").map { |heading| heading.text.strip }
  end

  test "All, Videos and Images filter by library" do
    films = Library.create!(name: "Films", path: "/films", kind: "local")
    get videos_path
    assert_select "select[name=library_id]", count: 0

    Library.create!(name: "Memes", path: "/memes", kind: "local")
    [@video, @image].each { |item| item.update!(library: films) }
    other = create(Video, "other.mp4")

    get media_path(library_id: films.id)
    assert_equal [@image, @video], shown

    get videos_path(library_id: films.id)
    assert_select "#videos_grid ##{dom_id(@video)}"
    assert_select "#videos_grid ##{dom_id(other)}", count: 0

    [media_path(library_id: films.id), videos_path(library_id: films.id), images_path(library_id: films.id)].each do |path|
      get path
      assert_equal ["All Libraries", "Films", "Memes"], css_select("select[name=library_id] option").map(&:text), path
      assert_select "select[name=library_id] option[selected]", "Films"
    end
  end

  test "the jobs chip opens the Jobs tab" do
    get media_path
    assert_select "a[href=?][data-queue-status-target=count][hidden]", jobs_path

    job = SolidQueue::Job.create!(queue_name: "default", class_name: "ScanJob", arguments: {})
    get media_path
    assert_select "a[href=?][data-queue-status-target=count]:not([hidden])", jobs_path, text: "1 job"
  ensure
    job&.destroy
  end

  test "the number of queries doesn't grow with the number of items" do
    get media_path
    few = count_queries { get media_path }
    10.times do |i|
      create(Image, "#{i}.png")
      create(Video, "#{i}.mp4", studio: studios(:studio)).people << people(:person)
    end
    assert_operator count_queries { get media_path }, :<=, few + 1 # the studio
  end

  private

  def shown
    css_select("#media input[name='ids[]']").map { |box| MediaItem.find(box["value"]) }
  end

  def count_queries(&)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
    count
  end

  def create(type, path, **attributes)
    type.new(path: path, **attributes).tap do |item|
      item.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      item.save!
    end
  end
end
