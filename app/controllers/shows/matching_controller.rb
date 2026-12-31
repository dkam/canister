# Shows that Canister wasn't sure about, for somebody to pick
class Shows::MatchingController < ApplicationController
  # GET /tv/matching
  def index
    @pagy, @shows = pagy(Show.needing_a_pick.order(Arel.sql("shows.title COLLATE NOCASE, shows.id")), limit: 20)
    @counts = Show.counts(@shows)
  end
end
