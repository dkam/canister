# Keeps the latest errors in the database. See ErrorReport.
Rails.application.config.after_initialize do
  # Looked up each time, because development reloads it
  subscriber = Object.new
  def subscriber.report(...) = ErrorReport::Subscriber.report(...)

  Rails.error.subscribe(subscriber)
end
