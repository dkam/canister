# An error that happened lately, in the web server or the job worker. Both use the same
# database, so either can show what went wrong in the other. Claude reads these through
# /mcp. Splat, if there is one, gets its own reports (config/initializers/sentry.rb).
#
# The same error in the same place is one row, counted. Messages are cleaned before
# they're saved.
class ErrorReport < ApplicationRecord
  KEEP = 500
  MESSAGE_LIMIT = 2_000
  MEDIA_ID = /\A[0-9a-z]{25}\z/

  belongs_to :media_item, optional: true

  # Rails.error calls this for everything reported to it
  module Subscriber
    def self.report(error, handled:, severity:, context:, source: nil)
      return if severity == :info || ActionDispatch::ExceptionWrapper.rescue_responses.key?(error.class.name)

      ErrorReport.record(error, context)
    rescue => e
      # Reporting an error must never cause another
      Rails.logger.error "Couldn't record #{error.class}: #{e.class} - #{ErrorScrubber.scrub(e.message)}"
    end
  end

  class << self
    def record(error, context = {})
      safe = SafeText.new
      where = source_of(context)
      location = location_of(error)
      media_item_id = media_item_id_in(context)
      fingerprint = Digest::SHA256.hexdigest([error.class.name, where, location, media_item_id].join("\n"))
      latest = {message: safe.clean(error.message.to_s, limit: MESSAGE_LIMIT), last_seen_at: Time.current,
                context: safe.clean(context.slice(:library, :path, :segment, :playback).compact)}

      report = create_with(error_class: error.class.name, source: where, location: location, media_item_id: media_item_id, **latest)
        .create_or_find_by!(fingerprint: fingerprint)
      if report.previously_new_record?
        forget_old
      else
        report.update_columns(latest)
        update_counters(report.id, occurrences: 1)
      end
    end

    private

    # "ScanJob" or "VideosController#show"
    def source_of(context)
      job, controller = context.values_at(:job, :controller)
      return job.class.name if job
      return "#{controller.class.name}##{controller.action_name}" if controller.respond_to?(:action_name)

      nil
    end

    # The first line that is Canister's own
    def location_of(error)
      root = "#{Rails.root}/"
      lines = Array(error.backtrace)
      line = lines.find { |entry| entry.start_with?(root) && !entry.start_with?("#{root}vendor/") } || lines.first
      line&.delete_prefix(root)
    end

    # The video or image that was being worked on or played
    def media_item_id_in(context)
      job, controller = context.values_at(:job, :controller)
      ids = [context[:video_id], *(job.arguments if job.respond_to?(:arguments))]
      ids.concat(controller.params.values_at(:video_id, :id)) if controller.respond_to?(:params)
      ids.find { |id| id.is_a?(String) && id.match?(MEDIA_ID) && MediaItem.exists?(id) }
    end

    def forget_old
      where(id: order(last_seen_at: :desc).offset(KEEP).select(:id)).delete_all
    end
  end
end
