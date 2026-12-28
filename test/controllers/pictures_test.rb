require "test_helper"
require "support/face_test_helper"

# Safari breaks pictures that are reached through a redirect to a changing address
class PicturesTest < ActionDispatch::IntegrationTest
  include FaceTestHelper

  setup do
    @video = videos(:video)
    @annie = person_named("Annie")
    @annie.image.attach(io: StringIO.new(JPEG), filename: "annie.jpg", content_type: "image/jpeg")
    @video.people << @annie
    named_face(@annie, 1)
    group_of(@video, 2)
  end

  test "pictures of people and faces have a lasting address, without a redirect" do
    # Her image, plus the faces on that page
    {video_path(@video) => 1 + 2, person_path(@annie) => 1 + 1, people_path => 1}.each do |page, count|
      get page
      addresses = pictures_of_people
      assert_equal count, addresses.size, page

      addresses.each do |address|
        get address
        assert_response :success, address
        assert_equal "image/jpeg", response.media_type
        assert_match "immutable", response.headers["Cache-Control"]
      end
      get page
      assert_equal addresses, pictures_of_people
    end
  end

  private

  # Leaves out the thumbnails of videos, which have their own action
  def pictures_of_people = css_select("img").map { |img| img["src"] }.grep_v(/screenshot/).compact_blank
end
