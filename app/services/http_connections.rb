require "net/http"

# Requests to other people's servers. Each has a connection of its own, unless it's made
# inside .keep, which holds on to one connection to each server until the block ends. On
# a distant server most of a small read is spent connecting, so a scan does that.
#
#   HttpConnections.keep do
#     HttpConnections.request(uri, Net::HTTP::Get.new(uri), open_timeout: 3, read_timeout: 10)
#   end
#
# What's kept belongs to the thread, as a Net::HTTP can only do one thing at a time.
#
# A server may close a connection that has been idle. Net::HTTP looks for that before
# each request and connects again, and repeats a request that fails on the way.
module HttpConnections
  # Connect again after this many seconds without a request. A router can forget an idle
  # connection without telling either end, and finding out means waiting for a timeout.
  MAX_IDLE = 30

  # Net::HTTP never repeats any others, so those don't risk a connection that may be gone
  REPEATABLE = %w[GET HEAD].freeze

  KEY = :canister_http_connections

  def self.keep
    return yield if kept # by something further out, which will close them

    connections = self.kept = {}
    begin
      yield
    ensure
      self.kept = nil
      connections.each_value { |http| close(http) }
    end
  end

  def self.request(uri, request, open_timeout:, read_timeout:)
    keeping = kept && REPEATABLE.include?(request.method)
    http = keeping ? (kept[[uri.scheme, uri.hostname, uri.port]] ||= build(uri)) : build(uri)
    http.open_timeout = open_timeout
    http.read_timeout = read_timeout
    http.start if keeping && !http.started?
    http.request(request)
  end

  def self.build(uri)
    Net::HTTP.new(uri.hostname, uri.port).tap do |http|
      http.use_ssl = uri.scheme == "https"
      http.keep_alive_timeout = MAX_IDLE
    end
  end
  private_class_method :build

  def self.close(http)
    http.finish if http.started?
  rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
    nil # it was gone already
  end
  private_class_method :close

  def self.kept = ActiveSupport::IsolatedExecutionState[KEY]
  private_class_method :kept

  def self.kept=(connections)
    ActiveSupport::IsolatedExecutionState[KEY] = connections
  end
  private_class_method :kept=
end
