require "test_helper"

class SharePreparerTest < ActiveSupport::TestCase
  setup do
    @dir = Dir.mktmpdir
    @video = videos(:video)
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "an ordinary MP4 is shared as it is, with a picture and a small copy" do
    share = prepare("clip.mp4", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac")

    assert_predicate share, :ready?
    assert_not share.converted.attached?
    assert_equal ["mjpeg", "640", "360"], probe(share.picture)
    assert_equal ["h264", "640", "360", "aac"], probe(share.preview)
  end

  test "anything else gets an MP4 that plays anywhere, without the file's own title" do
    {"10-bit.mp4" => %w[-c:v libx264 -pix_fmt yuv420p10le -c:a aac], "film.mkv" => %w[-c:v libx264 -pix_fmt yuv420p -c:a libopus],
     "old.avi" => %w[-c:v mpeg4 -c:a mp3]}.each do |name, options|
      share = prepare(name, *options)
      assert_equal ["h264", "640", "360", "aac"], probe(share.converted), name
      share.converted.open do |file|
        assert_equal "yuv420p", `ffprobe -v error -select_streams v -show_entries stream=pix_fmt -of csv=p=0 #{file.path}`.strip
        assert_no_match(/Secret/, `ffprobe -v error -show_entries format_tags -of default #{file.path}`)
      end
    end
  end

  test "the picture and the small copy stay under what Messages allows" do
    # Noise is as hard to compress as it gets
    share = prepare("noise.mp4", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac",
      source: "testsrc2=size=1280x720:rate=30:duration=20,noise=alls=80:allf=t", seconds: 20)
    assert_operator share.picture.byte_size + share.preview.byte_size, :<, 10_000_000
    assert_equal ["h264", "1280", "720", "aac"], probe(share.preview)
  end

  test "a portrait video stays upright, and one without sound works" do
    share = prepare("phone.mp4", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-an", source: "testsrc2=size=1080x1920:rate=30:duration=2")
    assert_equal ["h264", "720", "1280"], probe(share.preview)
  end

  test "says so when it can't be done" do
    @video.update_columns(path: "#{@dir}/gone.mp4", duration: 3, video_codec: "h264", audio_codec: "aac")
    share = @video.shares.create!
    assert_raises(FfmpegCommand::Error) { PrepareShareJob.perform_now(share.id) }
    assert_predicate share.reload, :failed?
  end

  private

  def prepare(name, *options, source: "testsrc2=size=640x360:rate=25:duration=3", seconds: 3)
    path = File.join(@dir, name)
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", source, "-f", "lavfi", "-i", "sine=duration=#{seconds}",
      "-metadata", "title=Secret", *options, path)
    @video.update_columns(path: path, duration: nil)
    share = Video.find(@video.id).shares.create!
    PrepareShareJob.perform_now(share.id)
    share.reload
  end

  def probe(attachment)
    attachment.open { |file| `ffprobe -v error -show_entries stream=codec_name,width,height -of csv=p=0 #{file.path}`.split(/[,\n]/) }
  end
end
