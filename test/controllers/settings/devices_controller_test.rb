require "test_helper"

class Settings::DevicesControllerTest < ActionDispatch::IntegrationTest
  test "shows the address to connect to, and only your own devices" do
    User.sole.devices.new(name: "Living Room", app: "Rivulet").connect!
    User.create!(issuer: "https://auth.example.com", subject: "sam").devices.new(name: "Bedroom", app: "Rivulet").connect!
    Device.ask(name: "Kitchen", app: "Rivulet")

    get settings_devices_path
    assert_select "code", "http://www.example.com/jellyfin"
    assert_select "li", text: /Rivulet on Living Room/, count: 1
    assert_no_match(/Bedroom|Kitchen/, response.body)
  end

  test "a wrong code connects nothing" do
    device = Device.ask(name: "Living Room", app: "Rivulet")
    ["", "000", device.code.succ].each { |code| post settings_devices_path, params: {code: code} }
    assert_match "No app is showing that code", flash[:alert]
    assert_not device.reload.approved?
  end

  test "disconnecting a device stops its token" do
    token = User.sole.devices.new(name: "Living Room", app: "Rivulet").connect!
    delete settings_device_path(Device.sole)
    assert_nil Device.authenticate(token)
  end

  test "can't disconnect somebody else's" do
    device = User.create!(issuer: "https://auth.example.com", subject: "sam").devices.new(name: "Bedroom")
    device.connect!
    assert_raises(ActiveRecord::RecordNotFound) { delete settings_device_path(device) }
    assert Device.exists?(device.id)
  end

  test "a device follows its user when two are merged" do
    other = User.create!(issuer: "https://auth.example.com", subject: "sam")
    token = other.devices.new(name: "Bedroom").connect!
    User.find_by!(subject: "dan").link({"iss" => "https://auth.example.com", "sub" => "sam", "name" => "Sam"})
    assert_equal "Sam", Device.authenticate(token).user.name
  end
end
