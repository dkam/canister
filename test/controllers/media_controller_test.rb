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
      {rating: 40} => [@gif, @video],
      {rating: 60} => [@video],
      {sort: "path", direction: "asc"} => [@video, @gif, @image]
    }.each do |params, expected|
      get media_path(params)
      assert_equal expected, shown, params.inspect
    end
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
