require "net/http"

module Faces
  # Asks a Visage server who a face belongs to. That's either the author's public
  # one on Hugging Face, or one the user runs. Sends the picture there, so only
  # call this when someone has asked for it.
  #
  # https://github.com/stashapp/CommunityScripts/tree/main/plugins/visage
  class VisageClient
    class Error < StandardError; end

    CLOUD_URL = "https://cc1234-stashface-onnx.hf.space"
    MAX_MATCHES = 5
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 60 # the public server can be slow to answer when it's busy

    Match = Struct.new(:name, :confidence, :url, keyword_init: true)

    def initialize(base_url)
      @base = base_url.chomp("/")
    end

    # jpeg: a picture of one face. Returns Matches, best first.
    def search(jpeg)
      event = post_json("/gradio_api/call/multiple_image_search", data: [upload(jpeg), MAX_MATCHES])
      id = event.is_a?(Hash) && event["event_id"]
      raise Error, "Visage sent an answer Canister doesn't understand." if id.blank?

      matches_in(result_of(request(Net::HTTP::Get.new(uri("/gradio_api/call/multiple_image_search/#{ERB::Util.url_encode(id)}")))))
    end

    private

    def upload(jpeg)
      post = Net::HTTP::Post.new(uri("/gradio_api/upload"))
      post.set_form([["files", StringIO.new(jpeg), {filename: "face.jpg", content_type: "image/jpeg"}]], "multipart/form-data")
      {path: Array(parse(request(post))).first, meta: {_type: "gradio.FileData"}}
    end

    def post_json(path, body)
      post = Net::HTTP::Post.new(uri(path), "Content-Type" => "application/json")
      post.body = body.to_json
      parse(request(post))
    end

    # The answer is a stream of server-sent events that ends with the result
    def result_of(stream)
      event = nil
      stream.each_line(chomp: true) do |line|
        event = line.delete_prefix("event:").strip if line.start_with?("event:")
        next unless line.start_with?("data:")
        raise Error, "Visage couldn't check this face. Try again." if event == "error"
        return parse(line.delete_prefix("data:")) if event == "complete"
      end
      raise Error, "Visage stopped before it answered. Try again."
    end

    def matches_in(result)
      faces = Array(result).first
      return [] if faces.is_a?(Hash) # {"error": "No faces detected"}

      # A crop can catch the edge of a second face. The one asked about is bigger.
      face = Array(faces).grep(Hash).max_by { |f| f.dig("area", "w").to_i * f.dig("area", "h").to_i }
      Array(face&.fetch("performers", nil)).grep(Hash).filter_map do |performer|
        name = performer["name"].to_s.squish
        next if name.blank?

        Match.new(name: name, confidence: performer["confidence"].to_i, url: web_url(performer["performer_url"]))
      end
    end

    # This ends up in a link, so don't let a server slip in a javascript: one
    def web_url(url) = url.to_s.match?(%r{\Ahttps?://}i) ? url : nil

    def uri(path) = URI.parse("#{@base}#{path}")

    def request(request)
      target = request.uri
      response = Net::HTTP.start(target.host, target.port, use_ssl: target.scheme == "https",
        open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) { |http| http.request(request) }
      raise Error, "Visage answered with an error (#{response.code})." unless response.is_a?(Net::HTTPSuccess)

      response.body.to_s.dup.force_encoding(Encoding::UTF_8)
    rescue SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError, Net::ProtocolError
      raise Error, "Couldn't reach Visage at #{target.host}."
    end

    def parse(json)
      JSON.parse(json)
    rescue JSON::ParserError
      raise Error, "Visage sent an answer Canister doesn't understand."
    end
  end
end
