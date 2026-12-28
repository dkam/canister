require "test_helper"

class SettingsControllerTest < ActionDispatch::IntegrationTest
  test "Visage starts off, using the public server" do
    get settings_path
    assert_response :success
    assert_select "input[type=checkbox][name='setting[visage_enabled]']:not([checked])"
    assert_equal Faces::VisageClient::CLOUD_URL, Setting.current.visage_server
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
end
