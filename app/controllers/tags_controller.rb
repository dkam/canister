class TagsController < ApplicationController
  # GET /tags
  def index
    @tags = Tag.left_joins(:media_items)
               .select("tags.*",
                 "COUNT(CASE WHEN media_items.type = 'Video' AND media_items.kind IS NOT 'clip' THEN 1 END) AS videos_count",
                 "COUNT(CASE WHEN media_items.kind = 'clip' THEN 1 END) AS clips_count",
                 "COUNT(CASE WHEN media_items.type = 'Image' THEN 1 END) AS images_count",
                 "(SELECT COUNT(*) FROM taggings t WHERE t.tag_id = tags.id AND t.taggable_type = 'VideoMarker') AS markers_count")
               .group("tags.id")
               .order("tags.name ASC")
  end

  # POST /tags
  def create
    tag = Tag.where(name: params[:name].strip).first_or_create!
    render json: { id: tag.id, name: tag.name }, status: :created
  rescue ActiveRecord::RecordInvalid => e
    render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
  end

  # GET /tags/search.json?q=term
  def search
    tags = Tag.order(:name)
    tags = tags.search_for(params[:q]) if params[:q].present?
    render json: tags.limit(20).map { |t| { id: t.id, name: t.name } }
  end
end
