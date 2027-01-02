require "test_helper"
require "socket"

# These talk to a real server on this machine, because WebMock has no connections to keep
class HttpConnectionsTest < ActiveSupport::TestCase
  # Answers with each connection's number. hang_up says when to close one: :after an
  # answer, without saying so, or :instead of its second answer. A block is given the
  # path and the range, and answers with something else.
  class Server
    attr_reader :port, :connections

    def initialize(hang_up: nil, &answer)
      @answer = answer
      @hang_up = hang_up
      @connections = 0
      @server = TCPServer.new("127.0.0.1", 0)
      @port = @server.addr[1]
      @threads = [Thread.new { loop { accept(@server.accept) } }]
    end

    def stop
      @threads.each(&:kill).each(&:join)
      @server.close
    end

    private

    def accept(socket)
      number = @connections += 1
      @threads << Thread.new { serve(socket, number) }
    end

    def serve(socket, number)
      answered = 0
      while (line = socket.gets)
        length = 0
        range = nil
        while (header = socket.gets.chomp).present?
          length = header.split.last.to_i if header.match?(/\Acontent-length:/i)
          range = Range.new(*header.scan(/\d+/).map(&:to_i)) if header.match?(/\Arange:/i)
        end
        socket.read(length)
        break if @hang_up == :instead && number == 1 && answered == 1

        body = @answer ? @answer.call(line.split[1], range) : number.to_s
        socket.write("HTTP/1.1 #{range ? 206 : 200} OK\r\nContent-Length: #{body.bytesize}\r\n\r\n")
        socket.write(body) unless line.start_with?("HEAD")
        answered += 1
        break if @hang_up == :after
      end
    ensure
      socket.close
    end
  end

  setup { WebMock.disable! }

  teardown do
    WebMock.enable!
    @server&.stop
  end

  test "each request has its own connection unless they're kept" do
    serve
    assert_equal %w[1 2], [get, get]
    assert_equal %w[3 3], HttpConnections.keep { [get, get] }
    assert_equal "4", get
  end

  test "a keep inside another shares its connections" do
    serve
    assert_equal %w[1 1 1], HttpConnections.keep { [get, HttpConnections.keep { get }, get] }
  end

  test "closes them if the block fails" do
    serve
    assert_raises(RuntimeError) { HttpConnections.keep { get && raise("no") } }
    assert_equal "2", get
  end

  test "connects again when the server has closed an idle connection" do
    serve(hang_up: :after)
    answers = HttpConnections.keep do
      Array.new(3) { get.tap { sleep 0.05 } }
    end
    assert_equal %w[1 2 3], answers
  end

  test "asks again when the connection goes in the middle of a request" do
    serve(hang_up: :instead)
    assert_equal %w[1 2 2], HttpConnections.keep { [get, get, get] }
  end

  test "carries on after a server was down" do
    serve
    HttpConnections.keep do
      gone = URI("http://127.0.0.1:#{TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }}/")
      2.times { assert_raises(Errno::ECONNREFUSED) { get(gone) } }
      assert_equal %w[1 1], [get, get]
    end
  end

  test "a request that can't be repeated has its own connection" do
    serve
    assert_equal %w[1 2 1], HttpConnections.keep { [get, request(Net::HTTP::Post), get] }
  end

  test "threads don't share them" do
    serve
    HttpConnections.keep do
      assert_equal ["1", "2", "1"], [get, Thread.new { get }.value, get]
    end
  end

  test "a scan reads everything from a server over one connection" do
    files = {"/a.mp4" => Random.new(1).bytes(200_000), "/b.mp4" => Random.new(2).bytes(200_000)}
    serve do |path, range|
      next '<a href="a.mp4">a</a> <a href="b.mp4">b</a>' if path == "/"

      range ? files[path][range] : files[path]
    end
    library = Library.create!(name: "Films", kind: "http", path: "http://127.0.0.1:#{@server.port}/")
    ScanService.run(library_id: library.id)

    assert_equal %w[a.mp4 b.mp4], library.media_files.order(:path).pluck(:path)
    assert_equal 1, @server.connections
  end

  private

  def serve(**, &) = @server = Server.new(**, &)

  def get(uri = nil) = request(Net::HTTP::Get, uri)

  def request(type, uri = nil)
    uri ||= URI("http://127.0.0.1:#{@server.port}/")
    HttpConnections.request(uri, type.new(uri.request_uri), open_timeout: 2, read_timeout: 2).body
  end
end
