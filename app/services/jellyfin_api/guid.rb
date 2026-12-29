# Jellyfin's ids are 32 hex digits. Canister's are the same number in base 36, so
# one becomes the other without keeping a table of them.
module JellyfinApi::Guid
  FORMAT = /\A\h{32}\z/

  def self.from_id(id) = ActiveRecord::Type::Uuid.base36_to_hex(id)

  # Nil for anything that isn't a Jellyfin id. Some apps put the dashes in.
  def self.to_id(guid)
    hex = guid.to_s.delete("-")
    ActiveRecord::Type::Uuid.hex_to_base36(hex) if hex.match?(FORMAT)
  end

  def self.to_ids(guids) = guids.to_s.split(/[,|]/).filter_map { |guid| to_id(guid) }

  # This server's own, which has to stay the same for apps to know it again
  def self.server
    Rails.application.key_generator.generate_key("canister/jellyfin server id", 16).unpack1("H*")
  end
end
