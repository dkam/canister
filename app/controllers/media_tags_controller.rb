# Adds a tag to, or removes it from, the items selected in the mixed grid
class MediaTagsController < ApplicationController
  # PATCH /media/tags
  def update
    selected = [MediaItem.where(id: Array(params[:ids])), Show.where(id: Array(params[:show_ids]))]
    name = params[:tag].to_s.strip
    return report("Type a tag first.", status: :unprocessable_entity) if name.empty?
    return report("Select something first.", status: :unprocessable_entity) if selected.all?(&:empty?)

    if params[:operation] == "remove"
      tag = Tag.find_by(name: name)
      count = tag ? selected.sum { |items| items.untag_all(tag) } : 0
      report("Removed “#{name}” from #{helpers.pluralize(count, "item")}.")
    else
      tag = Tag.find_or_create_by!(name: name)
      count = selected.sum { |items| items.tag_all(tag) }
      report("Added “#{name}” to #{helpers.pluralize(count, "item")}.")
    end
  end

  private

  def report(message, status: :ok)
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.update("tagging_status", html: ERB::Util.h(message)), status: status }
      format.html { redirect_back_or_to media_path, notice: message }
    end
  end
end
