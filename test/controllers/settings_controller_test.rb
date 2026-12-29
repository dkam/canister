require "test_helper"

class SettingsControllerTest < ActionDispatch::IntegrationTest
  test "Visage starts off, using the public server" do
    get settings_path
    assert_response :success
    assert_select "input[type=checkbox][name='setting[visage_enabled]']:not([checked])"
    assert_equal Faces::VisageClient::CLOUD_URL, Setting.current.visage_server
  end

  test "markers don't loop until that's turned on" do
    get settings_path
    assert_select "input[type=checkbox][name='setting[loop_markers]']:not([checked])"
    assert_not Setting.current.loop_markers?

    patch settings_path, params: {setting: {loop_markers: "1"}}
    assert Setting.current.loop_markers?

    get settings_path
    assert_select "input[type=checkbox][name='setting[loop_markers]'][checked]"
  end

  test "general settings, libraries, jobs, sign-in and devices are tabs of one settings area" do
    {settings_path => "General", libraries_path => "Libraries", jobs_path => "Jobs", settings_sign_in_path => "Sign-in", settings_devices_path => "Devices"}.each do |path, name|
      get path
      assert_response :success
      assert_select "h1", text: "Settings", count: 1
      assert_select "nav[aria-label=Settings]" do
        assert_select "a", count: 5
        assert_select "a[aria-current=page]", count: 1, text: name
      end
    end
  end

  test "the top navigation marks the section being shown" do
    {root_path => ["All", "page"], tags_path => ["Tags", "page"], settings_path => ["Settings", "page"], jobs_path => ["Settings", "true"]}.each do |path, (name, current)|
      get path
      assert_response :success
      assert_select "nav[data-controller~=hiding-header] a[aria-current]", count: 1, text: name do |links|
        assert_equal current, links.first["aria-current"]
      end
    end
  end

  test "saving keeps one row" do
    patch settings_path, params: {setting: {visage_enabled: "1", visage_url: ""}}
    patch settings_path, params: {setting: {visage_enabled: "1", visage_url: " http://192.168.1.50:7860/ "}}

    assert_redirected_to settings_path
    assert_equal 1, Setting.count
    assert Setting.current.visage_enabled?
    assert_equal "http://192.168.1.50:7860", Setting.current.visage_server
  end

  test "an address that isn't http is refused" do
    patch settings_path, params: {setting: {visage_enabled: "1", visage_url: "file:///etc/passwd"}}

    assert_response :unprocessable_entity
    assert_select "p", text: /must start with http/
    assert_equal 0, Setting.count
  end

  test "says which version and commit is running" do
    with_revision("0123456789abcdef") do
      get settings_path
      assert_select "a[href=?]", "#{Canister::SOURCE_URL}/releases/tag/v#{Canister::VERSION}", text: Canister::VERSION
      assert_select "a[href=?]", "#{Canister::SOURCE_URL}/commit/0123456789abcdef", text: "0123456"
    end
  end

  test "leaves out a commit it doesn't know" do
    with_revision("unknown") do
      get settings_path
      assert_select "dt", text: "Version"
      assert_select "dt", text: "Commit", count: 0
    end
  end

  private

  def with_revision(revision)
    original = Rails.application.config.x.revision
    Rails.application.config.x.revision = revision
    yield
  ensure
    Rails.application.config.x.revision = original
  end
end
