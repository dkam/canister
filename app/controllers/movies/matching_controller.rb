# Films that Canister wasn't sure about, for somebody to pick
class Movies::MatchingController < ApplicationController
  # GET /movies/matching
  def index
    @pagy, @videos = pagy(Video.needing_a_pick.includes(:library).order(:parsed_title, :path), limit: 20)
  end
end
