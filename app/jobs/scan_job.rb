class ScanJob < ApplicationJob
  queue_as :default

  def perform(library_id, scan_id = nil)
    library = Library.find(library_id)
    # Queued by a version that didn't record its scans
    return library.scan unless scan_id

    scan = Scan.find(scan_id)
    return unless scan.claim

    begin
      ScanService.run(library_id: library_id, scan: scan)
      scan.finish
      # Once it has all the episodes there are to go by
      Show.look_up(library)
    rescue
      scan.fail
      raise
    end
  end
end
