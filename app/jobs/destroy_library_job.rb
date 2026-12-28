class DestroyLibraryJob < ApplicationJob
  queue_as :default

  def perform(library_id)
    library = Library.find_by(id: library_id)
    return unless library

    # Suppress per-record broadcasts during teardown: each video destroy fires
    # its own after_commit refresh AND touches the library, so without this a
    # large library would enqueue thousands of redundant broadcast jobs.
    Library.suppressing_turbo_broadcasts do
      Video.suppressing_turbo_broadcasts do
        library.videos.find_each(batch_size: 100, &:destroy)
      end
    end

    library.destroy
  end
end
