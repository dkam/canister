require "test_helper"
require "support/tmdb_test_helper"

class Settings::TmdbControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TmdbTestHelper

  test "saves a key that TMDB accepts, and looks up the films" do
    stub_request(:get, "#{TmdbTestHelper::API}/authentication?api_key=#{TmdbTestHelper::KEY}").to_return_json(body: {success: true})
    video = video_of("Heat (1995).mkv")
    assert_enqueued_with(job: MatchMovieJob, args: [video.id]) do
      patch settings_tmdb_path, params: {setting: {tmdb_key: " #{TmdbTestHelper::KEY} "}}
    end
    assert_equal TmdbTestHelper::KEY, Setting.current.tmdb_key
    follow_redirect!
    assert_select "#tmdb input[placeholder=Saved]"
    assert_not_includes response.body, TmdbTestHelper::KEY
    assert_not_includes SafeText.new.clean("key #{TmdbTestHelper::KEY}"), TmdbTestHelper::KEY
  end

  test "doesn't replace a good key with a bad one" do
    connect_tmdb
    stub_request(:get, %r{/authentication}).to_return_json(status: 401, body: {success: false})
    patch settings_tmdb_path, params: {setting: {tmdb_key: "wrong"}}
    assert_response :unprocessable_entity
    assert_select "#tmdb [role=alert]", "TMDB didn’t accept that key."
    assert_equal TmdbTestHelper::KEY, Setting.current.tmdb_key
  end

  test "needs a key" do
    patch settings_tmdb_path, params: {setting: {tmdb_key: ""}}
    assert_select "#tmdb [role=alert]", "Enter your key."
  end

  test "removes the key" do
    connect_tmdb
    delete settings_tmdb_path
    assert_nil Setting.current.tmdb
  end

  test "TMDB gets its credit" do
    get settings_path
    assert_select "section", /This product uses the TMDB API but is not endorsed or certified by TMDB\./
  end
end
