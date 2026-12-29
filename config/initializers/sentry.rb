# Reports errors to Splat (https://github.com/dkam/splat), which speaks Sentry's
# protocol. Nothing is set up or sent without a DSN.
if ENV["SENTRY_DSN"].present?
  Sentry.init do |config|
    config.dsn = ENV["SENTRY_DSN"]
    config.environment = Rails.env
    config.release = Canister::VERSION

    # Rails.error.report, and the errors Solid Queue meets outside a job
    config.rails.register_error_subscriber = true

    # No page visit counts, and no trace headers on the requests Canister makes to
    # libraries, the sign-in provider or Visage.
    config.auto_session_tracking = false
    config.propagate_traces = false

    # No cookies, form contents or IP addresses, but do say what a job was working on
    config.send_default_pii = false
    config.data_collection.queues = true

    # What led up to the error. These two carry signed addresses.
    config.breadcrumbs_logger = [:active_support_logger]
    config.rails.active_support_logger_subscription_items = config.rails.active_support_logger_subscription_items
      .except("redirect_to.action_controller", "service_url.active_storage")

    config.before_send = ->(event, _hint) { ErrorScrubber.call(event) }

    # How long pages, jobs and the calls they make take. Each job is sampled by itself:
    # if jobs carried on the trace of the scan that queued them, they would all be
    # timed or none would.
    # TraceSampler and ErrorScrubber can only be used in blocks, because nothing
    # autoloads while the app starts.
    share = Float(ENV["SENTRY_TRACES_SAMPLE_RATE"].presence || 1).clamp(0.0, 1.0)
    if share.positive?
      config.traces_sampler = ->(context) { TraceSampler.rate(context, share: share) }
      config.rails.active_job_propagate_traces = false
      config.before_send_transaction = ->(event, _hint) { ErrorScrubber.transaction(event) }
    end
  end

  Sentry.set_tags(revision: Rails.application.config.x.revision)
end
