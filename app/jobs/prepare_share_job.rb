class PrepareShareJob < ApplicationJob
  include WaitsForLibrary

  # Share puts it in "media" for a short video
  queue_as :long

  def perform(share_id)
    share = Share.find(share_id)
    begin
      share.ready! if SharePreparer.new(share).prepare
    rescue
      share.update_columns(state: "failed")
      raise
    ensure
      share.broadcast_state if Share.exists?(share_id)
    end
  end

  private

  def media_item = Share.find_by(id: arguments.first)&.video
end
