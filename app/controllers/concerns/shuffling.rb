# A random order that stays the same from one page to the next. The first page picks a
# seed, and the link to the next one carries it (ApplicationHelper#next_page_path).
module Shuffling
  private

  # Ids end in random digits. Multiplying the last eight by numbers that depend on the
  # seed gives each row its own place.
  def shuffle(scope)
    @seed = params[:seed].to_i.nonzero? || Random.rand(1..2**31)
    random = Random.new(@seed)
    id = "#{scope.klass.table_name}.id"
    place = (25..32).map { |digit| "UNICODE(SUBSTR(HEX(#{id}), #{digit}, 1)) * #{random.rand(1..2**31)}" }.join(" + ")
    scope.reorder(Arel.sql("(#{place}) % 2147483647, #{id}"))
  end
end
