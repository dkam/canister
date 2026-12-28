class CleanupOrphansJob < ApplicationJob
  queue_as :default

  def perform
    CleanService.new.start
  end
end
