module Taggable
  extend ActiveSupport::Concern

  included do
    has_many :taggings, as: :taggable, dependent: :destroy
    has_many :tags, through: :taggings
  end

  class_methods do
    # Tags every record in the current scope with a handful of queries, however
    # many there are. Skips callbacks, so nothing is broadcast. Returns how many
    # records didn't have the tag yet.
    def tag_all(tag)
      transaction do
        tagged = Tagging.where(tag: tag, taggable_type: polymorphic_name).select(:taggable_id)
        untagged_ids = where.not(id: tagged).ids
        next 0 if untagged_ids.empty?

        Tagging.insert_all!(untagged_ids.map { |id|
          {id: ActiveRecord::Type::Uuid.generate, tag_id: tag.id, taggable_type: polymorphic_name, taggable_id: id}
        })
        unscoped.where(id: untagged_ids).touch_all
      end
    end

    # The reverse of tag_all. Returns how many records had the tag.
    def untag_all(tag)
      transaction do
        taggings = Tagging.where(tag: tag, taggable_type: polymorphic_name, taggable_id: ids)
        tagged_ids = taggings.pluck(:taggable_id)
        taggings.delete_all
        unscoped.where(id: tagged_ids).touch_all
      end
    end
  end

  def tag_list
    tags.map(&:name)
  end

  def has_tag(tag_name)
    Tag.where(name: tag_name.strip).first
  end

  def add_tag(tag_name)
    tag = Tag.where(name: tag_name.strip).first_or_create!
    if !tags.find_by(id: tag.id)
      tags << tag
      touch if persisted?
    end
  end

  def remove_tag(tag_name)
    tag = has_tag(tag_name)
    if tag
      tags.destroy(tag)
      touch if persisted?
    end
  end

  def remove_all_tags
    tags.destroy_all
    touch if persisted?
  end

  def all_tags=(names)
    self.tags = names.split(",").map do |name|
      Tag.where(name: name.strip).first_or_create!
    end
  end

end
