class McpTools::Activity < McpTools::Base
  tool_name "list_activity"
  reads "Streams and downloads", "Who is watching or downloading what, on which device, how much has been sent and how fast, and the downloads of the last week with whether each finished or was cut off. It counts what Canister has sent, so a device can be behind it, by a lot if a proxy in between stores what it passes on. Speeds average the last few seconds."

  def answer
    activity = ::Activity.new
    {
      now: activity.current.map { |transfer| about(transfer) },
      earlier_downloads: activity.earlier_downloads.map { |transfer| about(transfer) }
    }
  end

  private

  def about(transfer)
    {
      kind: transfer.kind, state: transfer.state, video: {id: transfer.video_id, title: transfer.video.full_title},
      user: transfer.user&.label || "someone with a shared link", device: transfer.client,
      from: {"file" => "the file", "conversion" => "converted as it is sent", "bucket" => "straight from the bucket, so nothing is measured"}[transfer.via],
      playing_at_seconds: transfer.watch&.position&.round, duration_seconds: (transfer.video.duration.to_f.round if transfer.watch),
      file_bytes: transfer.size, sent_up_to_byte: transfer.position, percent_sent: transfer.percent,
      total_bytes_sent: (transfer.bytes_sent unless transfer.via_bucket?),
      bytes_per_second: transfer.current_rate&.round, estimated_seconds_left: transfer.seconds_left,
      started: transfer.created_at, last_sent: transfer.active_at
    }.compact
  end
end
