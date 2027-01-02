# Which show this is, according to TMDB
class Shows::TmdbController < ApplicationController
  # A show's page on TMDB: themoviedb.org/tv/4607-lost/season/1
  LINK = %r{themoviedb\.org/tv/(\d+)}i
  IMDB_ID = /\btt\d{5,}\b/i

  before_action :set_show
  before_action :set_client, only: [:show, :update]
  rescue_from Tmdb::Error do |error|
    redirect_back fallback_location: @show, alert: error.message, status: :see_other
  end

  # GET /shows/:show_id/tmdb?q=
  # Searches TMDB, for when none of the guesses is right
  def show
    clues = ShowMatcher.clues(@show).last
    @query = params[:q].presence
    @guesses = search(@query) if @query
    @query ||= [clues.title, clues.year].compact.join(" ")
  end

  # PATCH /shows/:show_id/tmdb
  def update
    @show.match_tmdb(@client.show(params[:tmdb_id], seasons: @show.season_numbers), match: "picked")
    back
  end

  # DELETE /shows/:show_id/tmdb
  def destroy
    @show.remove_tmdb
    back
  end

  private

  def set_show
    @show = Show.find(params[:show_id])
  end

  def set_client
    @client = Setting.current.tmdb
    redirect_to settings_path, alert: "Add a TMDB key first." unless @client
  end

  # From the list, there's another to do
  def back
    redirect_to params[:from] == "matching" ? shows_matching_path : @show, status: :see_other
  end

  def search(query)
    if (id = query[LINK, 1] || query[IMDB_ID])
      [by_id(id)].compact
    else
      # A number can be an id, or a title such as "24"
      by_number = by_id(query.strip) if query.strip.match?(Tmdb::Client::ID)
      [by_number, *by_title(query)].compact.uniq { |guess| guess["id"] }
    end
  end

  # From TMDB, or IMDb if it starts with "tt"
  def by_id(id)
    id = @client.find_show(id.downcase, :imdb_id) if id.match?(IMDB_ID)
    ShowMatcher.guess(@client.show(id)) if id
  rescue Tmdb::NotFound
    nil
  end

  # "Shogun 2024" looks in that year, unless there's nothing: it could be "Space: 1999"
  def by_title(query)
    title, year = query.match(ShowMatcher::YEAR)&.captures
    found = @client.search_shows(title, year: year) if year
    found = @client.search_shows(query) if found.blank?
    found.first(10).map { |show| ShowMatcher.guess(show) }
  end
end
