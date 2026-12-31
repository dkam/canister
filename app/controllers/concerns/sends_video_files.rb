# Answers with a file's bytes, or the part of it a player asked for. Rails' send_file
# ignores Range headers entirely, and ActionController::Live strips Content-Length.
module SendsVideoFiles
  private

  # Yields the Range of bytes to send, and the block returns something to send them
  # from. No answer is longer than max, if that's given. With a version, a download that
  # was cut off can carry on, as long as the file is still the one it started with.
  def send_byte_range(size:, type:, max: nil, version: nil)
    return head :not_found unless size

    response.headers["Accept-Ranges"] = "bytes"
    # no-transform keeps Rack::Deflater from gzipping video
    response.headers["Cache-Control"] = "private, no-transform"

    response.headers["ETag"] = etag = %("#{version}") if version

    wanted = request.headers["Range"]
    wanted = nil if version && request.headers["If-Range"].present? && request.headers["If-Range"] != etag
    ranges = Rack::Utils.get_byte_ranges(wanted, size)

    if ranges == []
      response.headers["Content-Range"] = "bytes */#{size}"
      return head :range_not_satisfiable
    end

    if ranges&.one?
      range = ranges.first
      range = range.begin..[range.end, range.begin + max - 1].min if max
      response.status = :partial_content
      response.headers["Content-Range"] = "bytes #{range.begin}-#{range.end}/#{size}"
    else
      # No Range header, or several ranges at once: send the whole file
      range = 0..(size - 1)
    end

    response.headers["Content-Type"] = type
    response.headers["Content-Length"] = range.size.to_s
    self.response_body = request.head? ? [] : yield(range)
  end
end
