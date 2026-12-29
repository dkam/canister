namespace :metadata do
  desc "Import JSON metadata"
  task import: ["db:drop", "db:create", "db:migrate"] do
    ImportService.new.start
  end

  desc "Export JSON metadata."
  task export: :environment do
    ExportService.new.start
  end

  desc "Scan the stash directory for new files"
  task scan: :environment do
    ScanService.run
  end

  desc "Enqueue preview generation for all videos"
  task generate_previews: :environment do
    videos = Video.all
    puts "Enqueuing preview generation for #{videos.count} videos..."
    videos.each { |video| GeneratePreviewJob.perform_later(video.id) }
  end

  desc "Enqueue seek-bar preview generation for videos in libraries that build them"
  task generate_sprites: :environment do
    videos = Video.includes(:library).select(&:seek_previews?)
    puts "Enqueuing sprite generation for #{videos.count} videos..."
    videos.each { |video| GenerateSpriteJob.perform_later(video.id) }
  end

  desc "Queue remux/transcode jobs for all videos needing processing"
  task process_videos: :environment do
    videos = Video.needing_processing
    puts "Queuing #{videos.count} videos for processing..."
    videos.each { |video| TranscodeJob.perform_later(video.id) }
  end

  desc "Cleanup generated files for missing videos"
  task cleanup: :environment do
    CleanService.new.start
  end

  desc "Detect HLS stream-copy safety for videos missing the flag"
  task detect_hls_copy: :environment do
    videos = Video.where(hls_copy_safe: nil).where.not(duration: nil)
    puts "Enqueuing HLS copy-safety detection for #{videos.count} videos..."
    videos.each { |video| DetectHlsCopySafeJob.perform_later(video.id) }
  end
end
