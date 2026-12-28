# Serves the original file (or its pre-generated transcode) untouched, so the
# browser can seek natively with Range requests. No FFmpeg involved.
#
# Kept apart from StreamsController because ActionController::Live strips
# Content-Length, and because Rails' send_file ignores Range headers entirely.
class Videos::DirectStreamsController < ApplicationController
  # Browsers usually ask for "bytes=N-", meaning everything from N onwards. We
  # answer with at most this much and they come back for the next piece, so a
  # paused tab doesn't sit on a Puma thread for the length of the film.
  MAX_RANGE_BYTES = 8 * 1024 * 1024

  def show
    video = Video.find(params[:id])

    if (url = video.direct_url)
      return redirect_to url, allow_other_host: true
    end

    size = video.stream_file_size
    return head :not_found unless size

    response.headers["Accept-Ranges"] = "bytes"
    # no-transform keeps Rack::Deflater from gzipping video
    response.headers["Cache-Control"] = "private, no-transform"

    ranges = Rack::Utils.get_byte_ranges(request.headers["Range"], size)

    if ranges == []
      response.headers["Content-Range"] = "bytes */#{size}"
      return head :range_not_satisfiable
    end

    if ranges&.one?
      range = ranges.first
      range = range.begin..[range.end, range.begin + MAX_RANGE_BYTES - 1].min
      response.status = :partial_content
      response.headers["Content-Range"] = "bytes #{range.begin}-#{range.end}/#{size}"
    else
      # No Range header, or several ranges at once: send the whole file
      range = 0..(size - 1)
    end

    response.headers["Content-Type"] = video.direct_mime_type
    response.headers["Content-Length"] = range.size.to_s
    self.response_body = request.head? ? [] : video.each_stream_chunk(range)
  end
end
