class JellyfinApi::ImagesController < JellyfinApi::BaseController
  # The tag in the address stands in for a token. See JellyfinApi::Picture.
  skip_before_action :require_device

  # GET /jellyfin/Items/:id/Images/:type?tag=
  def show
    record = Video.find_by(id: record_id) || Show.find_by(id: record_id) || Person.find(record_id)
    blob = JellyfinApi::Picture.find(record, query["tag"], params[:type]) or return head(:not_found)

    expires_in 1.year, immutable: true
    send_data blob.download, disposition: "inline", type: blob.content_type
  end
end
