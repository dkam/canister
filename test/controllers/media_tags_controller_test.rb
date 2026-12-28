require "test_helper"

class MediaTagsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @video = create(Video, "a.mp4")
    @image = create(Image, "b.png")
    @other = create(Image, "c.png")
  end

  test "tags videos and images together, creating the tag, without duplicates" do
    @video.add_tag("cats")

    submit("cats ", [@video, @image])
    assert_includes response.body, "Added “cats” to 1 item."
    submit("cats", [@video, @image])
    assert_includes response.body, "to 0 items"

    assert_equal [%w[cats], %w[cats], []], tag_lists
    assert_equal [@image, @video].to_set, MediaItem.tags(Tag.where(name: "cats").ids).to_set
  end

  test "removes a tag from the selected items only" do
    [@video, @image, @other].each { |item| item.add_tag("cats") && item.add_tag("memes") }

    submit("cats", [@video, @image], operation: "remove")
    assert_includes response.body, "Removed “cats” from 2 items."
    assert_equal [%w[memes], %w[memes], %w[cats memes]], tag_lists
  end

  test "removing an unknown tag doesn't create it" do
    assert_no_difference("Tag.count") { submit("nope", [@video], operation: "remove") }
    assert_includes response.body, "from 0 items"
  end

  test "needs a tag and a selection" do
    assert_no_difference("Tag.count") do
      submit(" ", [@video])
      assert_response :unprocessable_entity
      submit("cats", [])
      assert_response :unprocessable_entity
    end
  end

  test "escapes the tag in its report" do
    submit("<b>cats</b>", [@video])
    assert_no_match "<b>", response.body
  end

  private

  def submit(tag, items, operation: "add")
    patch media_tags_path, params: {tag: tag, ids: items.map(&:id), operation: operation}, as: :turbo_stream
  end

  def tag_lists
    [@video, @image, @other].map { |item| item.reload.tag_list.sort }
  end

  def create(type, path)
    type.new(path: path).tap do |item|
      item.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      item.save!
    end
  end
end
