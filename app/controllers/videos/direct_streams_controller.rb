# Serves the original file (or its pre-generated transcode) untouched, so the
# browser can seek natively with Range requests. No FFmpeg involved.
class Videos::DirectStreamsController < ApplicationController
  include SendsVideoFiles

  # Browsers usually ask for "bytes=N-", meaning everything from N onwards. We
  # answer with at most this much and they come back for the next piece, so a
  # paused tab doesn't sit on a Puma thread for the length of the film.
  MAX_RANGE_BYTES = 8 * 1024 * 1024

  def show
    video = Video.find(params[:id])
    # A Download link says so, because the browser's requests don't
    transfer = {video: video, viewer: Transfer::Viewer.browser(Current.session, request), kind: params[:download] ? :download : :stream}

    if (url = video.direct_url)
      Transfer.start(**transfer, via: :bucket)
      return redirect_to url, allow_other_host: true
    end

    send_byte_range(size: video.stream_file_size, type: video.direct_mime_type, max: MAX_RANGE_BYTES, transfer: transfer) do |range|
      video.each_stream_chunk(range)
    end
  end
end
