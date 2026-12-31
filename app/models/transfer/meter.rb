# Counts the bytes of a response as the web server takes them, and passes them on. The
# server takes the next piece once the network has room for it, so this goes at the speed
# that the device does, give or take what's buffered on the way.
class Transfer::Meter
  SAVE_EVERY = 2.seconds

  # from: where in the file the bytes start. Nil if they aren't the file's own.
  def initialize(chunks, transfer, from: nil)
    @chunks = chunks
    @transfer = transfer
    @position = from
    @unsaved = 0
    @saved_at = now
  end

  def each
    ended = false
    @chunks.each do |chunk|
      yield chunk
      count(chunk.bytesize)
    end
    ended = true
  ensure
    save(ended: ended)
  end

  private

  def count(bytes)
    @unsaved += bytes
    @position += bytes if @position
    save if now - @saved_at >= SAVE_EVERY
  end

  def save(ended: nil)
    @transfer.sent(@unsaved, position: @position, ended: ended)
    @unsaved = 0
    @saved_at = now
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
