# Another name someone goes by: a birth name, a stage name or a spelling
class PersonAlias < ApplicationRecord
  belongs_to :person

  validates :name, presence: true
end
