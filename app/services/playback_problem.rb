# A stream that stopped in somebody's browser, as told by the player. There's a class for
# each kind, because errors are grouped by class.
class PlaybackProblem < StandardError
  # No picture for eight seconds, so the player loaded the stream again
  class Stalled < self; end

  # The browser gave an error partway through, so the player moved to the next stream
  class Failed < self; end

  # Nothing the player tried worked
  class GaveUp < self; end

  KINDS = {"stalled" => Stalled, "failed" => Failed, "gave_up" => GaveUp}.freeze
end
