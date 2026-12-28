require "test_helper"

class ThumbnailServiceTest < ActiveSupport::TestCase
  setup do
    @dir = Pathname.new(Dir.mktmpdir("thumbs", Rails.root.join("tmp")))
    @library = Library.create!(name: "Pictures", path: "/#{@dir.relative_path_from(Rails.root)}", kind: "local")
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "shrinks a large picture and records its real size" do
    picture(1600, 800).write_to_file(@dir.join("big.png").to_s)
    image = generate("big.png")

    assert_equal [1600, 800, false], [image.width, image.height, image.animated]
    assert_equal @dir.join("big.png").size.to_s, image.size
    assert_equal [640, 320], thumbnail(image).size
  end

  test "leaves a small picture at its own size" do
    picture(40, 30).write_to_file(@dir.join("small.webp").to_s)
    assert_equal [40, 30], thumbnail(generate("small.webp")).size
  end

  test "applies the camera's rotation" do
    rotated = picture(800, 400).mutate { |i| i.set_type!(GObject::GINT_TYPE, "orientation", 6) }
    rotated.write_to_file(@dir.join("phone.jpg").to_s)
    image = generate("phone.jpg")

    assert_equal [400, 800], [image.width, image.height]
    assert_equal [400, 800], thumbnail(image).size
  end

  test "keeps transparency" do
    picture(50, 50).bandjoin(0).write_to_file(@dir.join("sticker.png").to_s)
    assert thumbnail(generate("sticker.png")).has_alpha?
  end

  test "knows an animated GIF, even one named .jpg" do
    @dir.join("moving.gif").binwrite(gif(frames: 3))
    @dir.join("moving.jpg").binwrite(gif(frames: 3))
    @dir.join("still.gif").binwrite(gif(frames: 1))

    assert generate("moving.gif").animated
    assert generate("moving.jpg").animated
    refute generate("still.gif").animated
    assert_equal [20, 10], thumbnail(Image.find_by!(path: "moving.gif")).size
  end

  test "reads from remote libraries" do
    remote = Library.create!(name: "Remote pictures", path: "http://dav.test/", kind: "webdav")
    stub_request(:get, "http://dav.test/a%20b.gif").to_return(body: gif(frames: 2))

    image = record("a b.gif", remote)
    ThumbnailService.generate(image)
    assert image.animated
    assert image.thumbnail.attached?

    stub_request(:get, "http://dav.test/down.gif").to_return(status: 503)
    assert_raises(ThumbnailService::UnreadableError) { ThumbnailService.generate(record("down.gif", remote)) }
  end

  test "the job gives up on a damaged file" do
    @dir.join("bad.png").write("not a picture")
    image = record("bad.png")

    assert_nothing_raised { GenerateThumbnailJob.perform_now(image.id) }
    refute image.reload.thumbnail.attached?
  end

  private

  def picture(width, height) = (Vips::Image.black(width, height, bands: 3) + [200, 80, 40]).cast(:uchar).copy(interpretation: :srgb)

  # A 20x10 GIF89a, written by hand because not every libvips can save GIFs
  def gif(frames:)
    frame = [0x21, 0xF9, 4, 0, 10, 0, 0, 0].pack("C*") + ",".b + [0, 0, 20, 10, 0].pack("v4C") + lzw(200)
    "GIF89a".b + [20, 10, 0x80, 0, 0].pack("v2C3") + "\x00\x00\x00\xFF\xFF\xFF".b + frame * frames + ";".b
  end

  # Uncompressed LZW: a clear code before every pixel, all of them colour 1
  def lzw(pixels)
    codes = ([4, 1] * pixels) + [5]
    bits = codes.map { |code| code.to_s(2).rjust(3, "0").reverse }.join
    data = [bits].pack("b*")
    [2].pack("C") + data.scan(/.{1,255}/mn).map { |chunk| [chunk.bytesize].pack("C") + chunk }.join + "\0".b
  end

  def record(path, library = @library)
    Image.new(path: path, library: library).tap do |image|
      image.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      image.save!
    end
  end

  def generate(path) = record(path).tap { |image| ThumbnailService.generate(image) }

  def thumbnail(image) = Vips::Image.new_from_buffer(image.thumbnail.download, "")
end
