require "test_helper"

class ImagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @dir = Pathname.new(Dir.mktmpdir("images", Rails.root.join("tmp")))
    @library = Library.create!(name: "Memes", path: "/#{@dir.relative_path_from(Rails.root)}", kind: "local")
    @dir.join("cat.gif").binwrite("GIF89a" * 100)
    @cat = image("cat.gif", @library, animated: true)
    @dog = image("dog.png", @library)
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "index lists images, not videos" do
    get images_path
    assert_response :success
    assert_select "##{dom_id(@cat)}[data-controller=image-card]"
    assert_select "##{dom_id(@dog)}:not([data-controller])"
    assert_select "##{dom_id(videos(:video))}", count: 0
  end

  test "index filters by tag, type, library and search" do
    @cat.add_tag("cats")
    other = Library.create!(name: "Other", path: "/tmp/other", kind: "local")

    [{tags: [Tag.find_by!(name: "cats").id]}, {animated: "true"}, {q: "cat"}].each do |params|
      get images_path(params)
      assert_select "##{dom_id(@cat)}", {count: 1}, params.inspect
      assert_select "##{dom_id(@dog)}", {count: 0}, params.inspect
    end

    get images_path(library_id: other.id)
    assert_select "##{dom_id(@cat)}", count: 0
  end

  test "show and update" do
    tag = Tag.create!(name: "cats")
    patch image_path(@cat), params: {image: {title: "Grumpy", rating: 80, tag_ids: [tag.id]}}, as: :json
    assert_response :success
    assert_equal ["Grumpy", 80, ["cats"]], [@cat.reload.title, @cat.rating, @cat.tag_list]

    get image_path(@cat)
    assert_response :success
    assert_select "h1", "Grumpy"
    assert_select "[data-tag-select-param-value=image] option[selected]", "cats"

    patch image_path(@cat), params: {image: {tag_ids: []}}, as: :json
    assert_empty @cat.reload.tags
  end

  test "file sends the original from a local library" do
    get file_image_path(@cat)
    assert_response :success
    assert_equal ["image/gif", "600"], response.headers.values_at("Content-Type", "Content-Length")
    assert_equal @dir.join("cat.gif").binread, response.body.b

    get file_image_path(@dog) # never written to disk
    assert_response :not_found
  end

  test "file redirects to a bucket that allows direct links" do
    bucket = Library.create!(name: "Bucket", path: "s3://media", kind: "s3", endpoint: "http://s3.test", username: "k", password: "s", direct_links: true)
    get file_image_path(image("a.gif", bucket))
    assert_response :redirect
    assert_match %r{\Ahttp://s3\.test/media/a\.gif\?}, response.location
  end

  test "file relays from a bucket otherwise" do
    bucket = Library.create!(name: "Bucket", path: "s3://media", kind: "s3", endpoint: "http://s3.test", username: "k", password: "s")
    stub_request(:head, "http://s3.test/media/a.gif").to_return(headers: {"Content-Length" => "6"})
    stub_request(:get, "http://s3.test/media/a.gif").with(headers: {"Range" => "bytes=0-5"})
      .to_return(status: 206, body: "GIF89a", headers: {"Content-Length" => "6"})

    get file_image_path(image("a.gif", bucket))

    assert_response :ok
    assert_equal "GIF89a", response.body
    assert_equal "image/gif", response.media_type
  end

  test "thumbnail falls back to an uncached placeholder" do
    get thumbnail_image_path(@cat)
    assert_equal ["image/svg+xml", "no-store"], response.headers.values_at("Content-Type", "Cache-Control")

    @cat.thumbnail.attach(io: StringIO.new("webp"), filename: "t.webp", content_type: "image/webp")
    get thumbnail_image_path(@cat)
    assert_equal ["image/webp", "webp"], [response.media_type, response.body]
  end

  test "the other pages still render, and tags count both kinds" do
    videos(:video).add_tag("cats")
    @cat.add_tag("cats")

    get tags_path
    assert_select "a[href=?]", images_path(tags: [Tag.find_by!(name: "cats").id]), "1 image"
    assert_select "a[href=?]", videos_path(tags: [Tag.find_by!(name: "cats").id]), "1 video"

    [videos_path, video_path(videos(:video)), library_path(@library), edit_library_path(@library), jobs_path].each do |path|
      get path
      assert_response :success, path
    end
  end

  private

  def dom_id(record) = ActionView::RecordIdentifier.dom_id(record)

  def image(path, library, **attributes)
    Image.new(path: path, library: library, **attributes).tap do |image|
      image.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      image.save!
    end
  end
end
