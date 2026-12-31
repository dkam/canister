# What the search box in the header shows while someone types
class SearchesController < ApplicationController
  # GET /search?q=term
  def show
    @search = QuickSearch.new(params[:q])
    render layout: false
  end
end
