# A fingerprint of a file's content. Different types can't be compared.
class Checksum < ApplicationRecord
  # The Gallery, Video or Image with this content
  belongs_to :hashable, polymorphic: true
  # The copy it was read from. Imported items and galleries have none.
  belongs_to :media_file, optional: true

  validates :checksum_type, :hash_value, presence: true
end
