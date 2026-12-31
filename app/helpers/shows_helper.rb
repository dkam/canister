module ShowsHelper
  # Why Canister wasn't sure which show this is
  def show_match_problem(show)
    case show.tmdb_guesses&.dig("reason")
    when "title" then "The title isn’t quite the same."
    when "year" then "The title fits, but the year doesn’t."
    when "episodes" then "The title fits, but TMDB’s seasons and episodes are different."
    when "names" then "The title fits, but the episodes don’t look the same."
    when "several" then "More than one show fits."
    else "TMDB has nothing like it."
    end
  end
end
