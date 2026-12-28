require "vips"

# Reads an image once, records its dimensions, and attaches a WebP thumbnail.
class ThumbnailService
  class UnreadableError < StandardError; end

  # Wide enough for a card on a high-density screen. The height limit only
  # matters for very tall images, such as long screenshots.
  MAX_WIDTH = 640
  MAX_HEIGHT = 1920

  ANIMATED_LOADERS = /\A(gif|webp)load/

  def self.generate(image)
    data = image.read_file
    raise UnreadableError, "could not read #{image.path}" if data.blank?

    source = Vips::Image.new_from_buffer(data, "")
    width, height = source.width, source.height
    # EXIF orientations 5 to 8 are turned a quarter
    width, height = height, width if metadata(source, "orientation").to_i >= 5

    image.update!(
      size: data.bytesize,
      width: width,
      height: height,
      # The loader goes by content, so this holds for a GIF named .jpg
      animated: metadata(source, "vips-loader").to_s.match?(ANIMATED_LOADERS) && metadata(source, "n-pages").to_i > 1
    )

    # Applies the EXIF orientation. For animations it takes the first frame.
    thumbnail = Vips::Image.thumbnail_buffer(data, MAX_WIDTH, height: MAX_HEIGHT, size: :down, export_profile: "srgb")
    image.thumbnail.attach(
      io: StringIO.new(thumbnail.webpsave_buffer(Q: 80, strip: true)),
      filename: "thumbnail.webp",
      content_type: "image/webp"
    )
  end

  def self.metadata(source, name)
    source.get(name) unless source.get_typeof(name).zero?
  end
  private_class_method :metadata
end
