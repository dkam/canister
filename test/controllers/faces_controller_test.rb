require "test_helper"
require "support/face_test_helper"

class FacesControllerTest < ActionDispatch::IntegrationTest
  include FaceTestHelper
  include ActiveJob::TestHelper

  setup do
    @video = videos(:video)
    @video.update_columns(duration: 60, width: 1280, height: 720)
  end

  test "looking at a frame saves its faces and offers matches" do
    named_face(person_named("Annie"), 1)
    stale = Face.create_from!(found_face(5), video: @video)

    look_at_frame([found_face(1), found_face(2)])

    assert_response :success
    assert_select "button[aria-label='Name this face']", 2
    assert_select "form button", text: /Annie\s+likely/, count: 1
    assert_equal 2, @video.faces.leftover.count
    refute Face.exists?(stale.id)
  end

  test "uses the frame from the browser when it sends one" do
    seen = nil
    found = [found_face(1, at: 3.2)]
    with_method(Faces::FrameScan, :call, ->(_video, at:) { raise "fetched the frame again" }) do
      with_method(Faces::FrameScan, :faces_in, ->(jpeg, at:) { seen = [jpeg, at]; found }) do
        post video_frame_faces_path(@video), params: {at: "3.2", frame: upload(FaceTestHelper::JPEG)}
      end
    end

    assert_response :success
    assert_equal [FaceTestHelper::JPEG, 3.2], seen
    assert_equal [3200], @video.faces.leftover.pluck(:at_ms)
  end

  test "fetches the frame itself when it's sent something that isn't a JPEG" do
    found = [found_face(1)]
    with_method(Faces::FrameScan, :call, ->(_video, at:) { found }) do
      post video_frame_faces_path(@video), params: {at: "3.2", frame: upload("<svg/>")}
    end

    assert_response :success
  end

  test "a frame with no faces says so" do
    look_at_frame([])

    assert_response :not_found
    assert_equal "No faces found in this frame.", response.body
  end

  test "an unreadable frame says so" do
    unavailable = Faces::FrameScan::FrameUnavailable
    with_method(Faces::FrameScan, :call, ->(_video, at:) { raise unavailable }) do
      post video_frame_faces_path(@video), params: {at: 3}, as: :json
    end

    assert_response :service_unavailable
    assert_equal "text/plain", response.media_type
  end

  test "naming a face adds the person, and offers to look for others" do
    face = Face.create_from!(found_face(1), video: @video)

    assert_no_enqueued_jobs(only: CastCheckJob) do
      patch face_path(face), params: {name: "Annie"}, as: :turbo_stream
    end

    assert_response :success
    assert_equal ["Annie"], @video.reload.people.map(&:name)
    assert_select "turbo-stream[target='face_#{face.id}']", text: /Annie/
    assert_select "turbo-stream[target='people-picker'] option[selected]", text: "Annie"
    assert_select "turbo-stream[target='cast-check'] button", text: "Look for others in this video"
  end

  test "asks which person it is when several have the name" do
    face = Face.create_from!(found_face(1), video: @video)
    annie = person_named("Annie")
    annie.update!(note: "Norwegian singer")
    person_named("Annie")

    assert_no_difference("Person.count") { patch face_path(face), params: {name: "Annie"}, as: :turbo_stream }
    assert_nil face.reload.person
    assert_select "turbo-stream[target='which_face_#{face.id}'] button", 3
    assert_select "button", text: "Annie (Norwegian singer) · 0 videos"

    assert_difference("Person.count") { patch face_path(face), params: {person_id: "", new_name: "Annie"}, as: :turbo_stream }
    refute_equal annie, face.reload.person
  end

  test "a face can't be saved without a name" do
    face = Face.create_from!(found_face(1), video: @video)
    patch face_path(face), params: {name: ""}, as: :turbo_stream

    assert_response :unprocessable_entity
    assert_nil face.reload.person
  end

  test "a wrongly saved face can be removed from the person's page" do
    annie = person_named("Annie")
    face = named_face(annie, 1)
    get person_path(annie)
    assert_select "#face_#{face.id}"

    delete face_path(face), as: :turbo_stream

    assert_response :success
    refute Face.exists?(face.id)
  end

  test "a face can be made primary, and becomes the person's picture" do
    annie = person_named("Annie")
    first, second = [10, 12].map { |size| named_face(annie, 1, crop: picture(size)) }
    annie.picture_from(first)

    get person_path(annie)
    assert_select "#face_#{first.id}", text: /Primary/
    assert_select "#face_#{second.id} form:not([data-turbo-confirm]) button", text: "Make primary"

    post make_primary_face_path(second), as: :turbo_stream

    assert_response :success
    assert_equal picture(12), annie.reload.image.download
    assert_select "turbo-stream[target='person-picture'] img[src='#{rails_storage_proxy_path(annie.image)}']"
    assert_select "turbo-stream[target='person-faces'] #face_#{second.id}", text: /Primary/
    assert_select "turbo-stream[target='person-faces'] #face_#{first.id} button", text: "Make primary"

    delete face_path(second), as: :turbo_stream
    assert_equal picture(12), annie.reload.image.download
  end

  test "asks before replacing a picture that isn't one of the faces" do
    annie = person_named("Annie")
    annie.image.attach(io: StringIO.new(picture(10)), filename: "annie.jpg", content_type: "image/jpeg")
    named_face(annie, 1)

    get person_path(annie)
    assert_select "form[data-turbo-confirm] button", text: "Make primary", count: 1
  end

  test "a face without a name can't be made primary" do
    face = Face.create_from!(found_face(1), video: @video)
    post make_primary_face_path(face), as: :turbo_stream
    assert_response :unprocessable_entity
  end

  test "the video page asks about each group, and naming or skipping one removes it" do
    named, skipped = group_of(@video, 1), group_of(@video, 2)
    @video.update_columns(cast_check: "done")

    get video_path(@video)
    assert_response :success
    assert_select "#cast-check [id^=face_group_] input[name=new_name]", 2

    patch face_group_path(named), params: {name: "Annie"}, as: :turbo_stream
    assert_select "turbo-stream[target='cast-check'] [id^=face_group_] input[name=new_name]", 1

    delete face_group_path(skipped), as: :turbo_stream
    assert_select "turbo-stream[target='cast-check']", text: /No one else to name/
    assert_equal ["Annie"], @video.reload.people.map(&:name)
  end

  test "unnamed people can be combined, and named as one later" do
    first, second, other = group_of(@video, 1, count: 3), group_of(@video, 2), group_of(@video, 3)
    get video_path(@video)
    assert_select "#cast-check input[type=checkbox][name='face_group_ids[]'][form='combine-faces']", 3
    assert_select "form#combine-faces[action='#{video_face_combination_path(@video)}']"

    post video_face_combination_path(@video), params: {face_group_ids: [first.id, second.id]}, as: :turbo_stream

    assert_select "turbo-stream[target='cast-check'] [id^=face_group_][data-question]", 2
    assert_equal [5, 5], [first.reload.appearances, first.faces.count]
    assert_equal [first, other].map(&:id).sort, @video.face_groups.ids.sort

    patch face_group_path(first), params: {name: "Annie"}, as: :turbo_stream
    assert_equal 5, Person.find_by!(name: "Annie").faces.count
  end

  test "combining leaves out anyone from another video, and anyone already answered" do
    mine, theirs = group_of(@video, 1), group_of(Video.create!(path: "other.mp4"), 2)

    post video_face_combination_path(@video), params: {face_group_ids: [mine.id, theirs.id, "gone"]}, as: :turbo_stream

    assert_response :success
    assert_equal 2, FaceGroup.count
    refute mine.reload.combined?
  end

  test "starting a check shows that it's running" do
    assert_enqueued_with(job: CastCheckJob) { post video_cast_check_path(@video), as: :turbo_stream }
    assert_select "turbo-stream[target='cast-check'] [role=status]"
  end

  test "Visage is off until it's turned on in settings" do
    face = Face.create_from!(found_face(1), video: @video)
    post ask_visage_face_path(face), as: :turbo_stream
    assert_response :forbidden
    assert_not_requested :any, /.*/

    look_at_frame([found_face(1)])
    assert_select "button", text: "Ask Visage", count: 0
  end

  test "Visage's suggestions can be picked, for a face or a group" do
    Setting.create!(visage_enabled: true, visage_url: "http://visage.test:7860")
    stub_request(:post, "http://visage.test:7860/gradio_api/upload").to_return(body: '["/tmp/f.jpg"]')
    stub_request(:post, "http://visage.test:7860/gradio_api/call/multiple_image_search").to_return(body: '{"event_id": "e"}')
    stub_request(:get, "http://visage.test:7860/gradio_api/call/multiple_image_search/e").to_return(
      body: "event: complete\ndata: #{[[{area: {w: 1, h: 1}, performers: [{name: "Jane Doe", confidence: 91, performer_url: "https://stashdb.org/performers/1"}]}]].to_json}\n\n"
    )
    face = Face.create_from!(found_face(1), video: @video)

    look_at_frame([found_face(1)])
    assert_select "button", text: "Ask Visage", count: 1
    face = @video.faces.leftover.sole

    post ask_visage_face_path(face), as: :turbo_stream
    assert_select "turbo-stream[target='visage_face_#{face.id}'] button", text: "Jane Doe"
    post ask_visage_face_group_path(group_of(@video, 2)), as: :turbo_stream
    assert_select "button", text: "Jane Doe"

    patch face_path(face), params: {name: "Jane Doe", url: "https://stashdb.org/performers/1"}, as: :turbo_stream
    assert_equal "https://stashdb.org/performers/1", Person.find_by!(name: "Jane Doe").url
  end

  test "Visage trouble is shown beside the face" do
    Setting.create!(visage_enabled: true, visage_url: "http://visage.test")
    stub_request(:post, "http://visage.test/gradio_api/upload").to_timeout
    face = Face.create_from!(found_face(1), video: @video)

    post ask_visage_face_path(face), as: :turbo_stream

    assert_response :success
    assert_select "turbo-stream", text: /Couldn't reach Visage at visage.test/
  end

  private

  def picture(size) = Vips::Image.black(size, size, bands: 3).jpegsave_buffer

  def upload(content) = Rack::Test::UploadedFile.new(StringIO.new(content.dup), "image/jpeg", true, original_filename: "frame.jpg")

  def look_at_frame(found)
    with_method(Faces::FrameScan, :call, ->(_video, at:) { found }) do
      post video_frame_faces_path(@video), params: {at: 3.2}, as: :json
    end
  end
end
