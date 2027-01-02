# Guesses how long a scan has to go, from how long its files have been taking. Files that
# are already known take next to no time, so only the others are measured and counted.
# That's what keeps a scan that started again, and skips thousands, from looking quick.
class Scan::Pace
  # Nothing is said until this much has been measured
  ENOUGH_FILES = 20
  ENOUGH_SECONDS = 60
  # About how far back it looks, so that the guess follows a connection that slows down
  MEMORY = 300.0

  # left: how many files there are to measure
  def initialize(left)
    @left = left
    start_over
  end

  # Called as each file is about to start, which is when the one before it ended.
  # measured: whether this one counts
  def next_file(measured:, now: Process.clock_gettime(Process::CLOCK_MONOTONIC))
    add(now - @started) if @started
    @started = (now if measured)
  end

  def seconds_left
    return if @files < ENOUGH_FILES || @measured < ENOUGH_SECONDS

    (@left * @seconds / @weight).round
  end

  private

  def add(seconds)
    @left -= 1
    # It got stuck, so what came before says little about what comes next
    return start_over if seconds > Scan::STALLED_AFTER

    fade = Math.exp(-seconds / MEMORY)
    @seconds = @seconds * fade + seconds
    @weight = @weight * fade + 1
    @files += 1
    @measured += seconds
  end

  def start_over
    @files = 0
    @measured = @seconds = @weight = 0.0
  end
end
