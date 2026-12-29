require "test_helper"

class QueueConfigTest < ActiveSupport::TestCase
  test "every queue that jobs go to has a worker" do
    Rails.application.eager_load!
    workers = Rails.application.config_for(:queue)[:workers].flat_map { |worker| Array(worker[:queues]) }
    used = (ApplicationJob.descendants + [SolidQueue::RecurringJob]).map { |job| job.new.queue_name }.uniq

    assert_empty used - workers
  end
end
