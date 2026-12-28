require "test_helper"

class MediaItemTest < ActiveSupport::TestCase
  setup do
    @video = create(Video, "holiday cat.mp4")
    @image = create(Image, "cat meme.gif", animated: true)
    @still = create(Image, "dog.png")
  end

  test "videos and images share a table but not a scope" do
    assert_equal [@video, @image, @still].map(&:id).sort, MediaItem.where(id: [@video, @image, @still]).ids.sort
    assert_not Video.exists?(@image.id)
    assert_not Image.exists?(@video.id)
  end

  test "filters by tag across both, matching only items with every tag" do
    [@video, @image].each { |item| item.add_tag("cats") }
    @image.add_tag("memes")
    cats, memes = Tag.where(name: %w[cats memes]).order(:name).ids

    assert_equal [@image, @video].to_set, MediaItem.tags([cats]).to_set
    assert_equal [@image], MediaItem.tags([cats, memes]).to_a
    assert_equal [@video], Video.tag_id(cats).to_a
    assert_equal [[@video], [@image]], [Tag.find(cats).videos.to_a, Tag.find(cats).images.to_a]
  end

  test "filters videos by person" do
    person = people(:person)
    @video.people << person
    assert_equal [@video], Video.filter(filter_people: [person.id]).to_a
    assert_equal [@video], person.videos.to_a
  end

  test "searches both, or one of them" do
    assert_equal [@image, @video].to_set, MediaItem.full_search("cat").to_set
    assert_equal [@image], Image.full_search("cat").to_a

    @image.destroy
    assert_equal [@video], MediaItem.full_search("cat").to_a
  end

  test "rebuilding the index of a type with no records leaves the other alone" do
    Image.destroy_all
    Image.rebuild_search_index_in_batches
    Image.rebuild_search_index
    assert_equal [@video], MediaItem.full_search("cat").to_a

    MediaItem.rebuild_search_index_in_batches
    assert_equal [@video], MediaItem.full_search("cat").to_a
  end

  test "tells animated images from still ones" do
    assert_equal [@image], Image.filter(animated: "true").to_a
    assert_equal [@still], Image.filter(animated: "false").to_a
  end

  private

  def create(type, path, **attributes)
    type.new(path: path, **attributes).tap do |item|
      item.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      item.save!
    end
  end
end
