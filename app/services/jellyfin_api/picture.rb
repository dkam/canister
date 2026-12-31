# Apps load pictures without saying who they are, so a picture's address has to prove
# that Canister gave it out. Jellyfin puts a tag in the address, which changes when
# the picture does. Here the tag is signed as well.
module JellyfinApi::Picture
  # Nil if there's no picture. Only shows and films have a backdrop of their own.
  def self.tag(record, type = "Primary")
    blob = attachment(record, type)&.blob
    sign(record.id, blob.id) if blob
  end

  # The picture behind a tag, if the tag was made for this record and is still current
  def self.find(record, tag, type = "Primary")
    blob = attachment(record, type)&.blob
    blob if blob && ActiveSupport::SecurityUtils.secure_compare(sign(record.id, blob.id), tag.to_s)
  end

  def self.attachment(record, type)
    case record
    when Video
      movie = record.known_movie
      own = type.casecmp?("Backdrop") ? movie&.backdrop_attachment : movie&.poster_attachment
      own || record.screenshots.min_by(&:id)&.image_attachment
    when Person then record.image_attachment
    when Show
      own = type.casecmp?("Backdrop") ? record.backdrop_attachment : record.poster_attachment
      own || (attachment(record.stand_in, type) if record.stand_in)
    end
  end

  def self.sign(*parts)
    key = Rails.application.key_generator.generate_key("canister/jellyfin pictures", 32)
    OpenSSL::HMAC.hexdigest("SHA256", key, parts.join("/")).first(32)
  end
  private_class_method :sign
end
