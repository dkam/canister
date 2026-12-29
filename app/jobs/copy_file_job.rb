# Copies can take hours, so they have a queue of their own
class CopyFileJob < ApplicationJob
  queue_as :copies

  def perform(file_copy_id)
    FileCopier.new(FileCopy.find(file_copy_id)).call
  end
end
