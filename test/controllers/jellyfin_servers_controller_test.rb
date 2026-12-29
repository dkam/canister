require "test_helper"
require "support/jellyfin_test_helper"

class JellyfinServersControllerTest < ActionDispatch::IntegrationTest
  include JellyfinTestHelper

  test "adds a server by its address, following where it has moved to" do
    stub_request(:get, "https://old.test/System/Info/Public").to_return(status: 301, headers: {"Location" => "#{URL}/System/Info/Public"})
    stub_jellyfin(:get, "/System/Info/Public", {"Id" => SERVER_ID, "ServerName" => "Sam's"})

    2.times { post jellyfin_servers_path, params: {address: "old.test/web/index.html#/home"} }
    server = JellyfinServer.sole
    assert_redirected_to jellyfin_server_path(server)
    assert_equal ["Sam's", URL], server.values_at(:name, :url)

    follow_redirect!
    assert_select "form[action=?] input[type=password]", sign_in_jellyfin_server_path(server)
  end

  test "says so when there's no server there" do
    stub_request(:get, "https://empty.test/System/Info/Public").to_return(body: "<html>")
    stub_request(:get, "https://insecure.test/System/Info/Public").to_return(status: 301, headers: {"Location" => "http://insecure.test/System/Info/Public"})
    stub_request(:get, "https://down.test/System/Info/Public").to_timeout

    ["empty.test", "insecure.test", "down.test", "", "https://a.test/$(x)", "ftp://a.test"].each do |address|
      post jellyfin_servers_path, params: {address: address}
      assert_response :unprocessable_entity, address
    end
    assert_equal 0, JellyfinServer.count
  end

  test "a server that turns up at a new address isn't sent the old one's token" do
    server = signed_in_server
    server.update!(url: "https://new.test")
    assert_not server.reload.signed_in?
  end

  test "signs in, and says so if it can't" do
    server = signed_in_server(access_token: nil)
    signing_in = stub_request(:post, "#{URL}/Users/AuthenticateByName").with(body: {Username: "dan", Pw: "pw"}.to_json)

    signing_in.to_return(status: 401)
    post sign_in_jellyfin_server_path(server), params: {username: "dan", password: "pw"}
    assert_equal "The server didn’t accept that username and password.", flash[:alert]

    signing_in.to_return(body: {"AccessToken" => "new", "User" => jellyfin_user(downloads: true)}.to_json)
    post sign_in_jellyfin_server_path(server), params: {username: "dan", password: "pw"}
    assert_equal ["new", USER_ID, true], server.reload.values_at(:access_token, :user_id, :allows_downloads)
  end

  test "signs in with Quick Connect" do
    server = signed_in_server(access_token: nil)
    stub_jellyfin(:post, "/QuickConnect/Initiate", {"Code" => "408096", "Secret" => "shh"})
    post quick_connect_jellyfin_server_path(server)
    follow_redirect!
    assert_select "p", text: "408096"

    stub_jellyfin(:get, "/QuickConnect/Connect", {"Authenticated" => false}, query: {secret: "shh"})
    post quick_connect_jellyfin_server_path(server), params: {approved: true}
    assert_not server.reload.signed_in?

    stub_jellyfin(:get, "/QuickConnect/Connect", {"Authenticated" => true}, query: {secret: "shh"})
    stub_jellyfin(:post, "/Users/AuthenticateWithQuickConnect", {"AccessToken" => "new", "User" => jellyfin_user})
    post quick_connect_jellyfin_server_path(server), params: {approved: true}
    assert server.reload.signed_in?
  end

  test "adds the ticked libraries and leaves out those without videos" do
    server = signed_in_server
    stub_views(["Movies", VIEW_ID, "movies"], ["Shows", "a" * 32, "tvshows"], ["Songs", "b" * 32, "music"])

    get jellyfin_server_path(server)
    assert_select "input[type=checkbox]", 2

    assert_enqueued_with(job: ScanJob) do
      patch jellyfin_server_path(server), params: {view_ids: [VIEW_ID, "b" * 32]}
    end
    library = server.libraries.sole
    assert_equal ["Movies (Sam's)", "jellyfin", true], library.values_at(:name, :kind, :read_only)

    get jellyfin_server_path(server)
    assert_select "input[type=checkbox]", 1
    assert_select "a[href=?]", library_path(library), text: "Added"
  end

  test "a server that's offline or has signed Canister out still has a page" do
    server = signed_in_server
    stub_request(:get, /UserViews/).to_timeout
    get jellyfin_server_path(server)
    assert_select "p", text: /didn’t answer/

    stub_request(:get, /UserViews/).to_return(status: 401)
    get jellyfin_server_path(server)
    assert_response :success
    assert_select "input[type=password]"
  end

  test "is removed once its libraries are, and signs out" do
    server = signed_in_server
    library = server.add_library(VIEW_ID, "Movies")
    delete jellyfin_server_path(server)
    assert JellyfinServer.exists?(server.id)

    library.destroy!
    sign_out = stub_jellyfin(:post, "/Sessions/Logout", status: 204)
    delete jellyfin_server_path(server)
    assert_requested sign_out
    assert_equal 0, JellyfinServer.count
  end

  test "a Jellyfin library's settings leave out where it is" do
    library = signed_in_server.add_library(VIEW_ID, "Movies")
    stub_jellyfin(:get, "/Users/Me", jellyfin_user)

    get library_path(library)
    assert_response :success
    get libraries_path
    assert_select "td", text: URL
    get edit_library_path(library)
    assert_select "input[name='library[path]'], select[name='library[kind]'], input[name='library[password]']", 0

    patch library_path(library), params: {library: {name: "Sam's films", kind: "local", path: "/etc"}}
    assert_equal ["Sam's films", "jellyfin", server_path], library.reload.values_at(:name, :kind, :path)
  end

  private

  def server_path = "jellyfin://#{SERVER_ID}/#{VIEW_ID}"
end
