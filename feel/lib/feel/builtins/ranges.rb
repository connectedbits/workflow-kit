# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.7 Range functions (DMN 1.5 Table 78). A point is any value
    # that isn't a range. Comparisons that can't be made, as with an
    # unbounded endpoint, are null, and combine three-valued.
    point = :point
    range = :range
    define("before", point, point) { |a, b| lt(a, b) }
    define("before", point, range) { |p, r| any(lt(p, r.start), all(eq(p, r.start), !r.start_included)) }
    define("before", range, point) { |r, p| any(lt(r.end, p), all(eq(r.end, p), !r.end_included)) }
    define("before", range, range) do |r1, r2|
      any(lt(r1.end, r2.start), all(!r1.end_included || !r2.start_included, eq(r1.end, r2.start)))
    end
    define("after", point, point) { |a, b| lt(b, a) }
    define("after", point, range) { |p, r| any(lt(r.end, p), all(eq(p, r.end), !r.end_included)) }
    define("after", range, point) { |r, p| any(lt(p, r.start), all(eq(r.start, p), !r.start_included)) }
    define("after", range, range) do |r1, r2|
      any(lt(r2.end, r1.start), all(!r1.start_included || !r2.end_included, eq(r1.start, r2.end)))
    end
    define("meets", range, range) { |r1, r2| all(r1.end_included, r2.start_included, eq(r1.end, r2.start)) }
    define("met by", range, range) { |r1, r2| all(r1.start_included, r2.end_included, eq(r1.start, r2.end)) }
    define("overlaps", range, range) do |r1, r2|
      all(any(lt(r2.start, r1.end), all(eq(r1.end, r2.start), r1.end_included, r2.start_included)),
          any(lt(r1.start, r2.end), all(eq(r1.start, r2.end), r1.start_included, r2.end_included)))
    end
    define("overlaps before", range, range) do |r1, r2|
      all(any(lt(r1.start, r2.start), all(eq(r1.start, r2.start), r1.start_included, !r2.start_included)),
          any(lt(r2.start, r1.end), all(eq(r1.end, r2.start), r1.end_included, r2.start_included)),
          any(lt(r1.end, r2.end), all(eq(r1.end, r2.end), !r1.end_included || r2.end_included)))
    end
    define("overlaps after", range, range) do |r1, r2|
      all(any(lt(r2.start, r1.start), all(eq(r2.start, r1.start), r2.start_included, !r1.start_included)),
          any(lt(r1.start, r2.end), all(eq(r2.end, r1.start), r2.end_included, r1.start_included)),
          any(lt(r2.end, r1.end), all(eq(r2.end, r1.end), !r2.end_included || r1.end_included)))
    end
    define("finishes", point, range) { |p, r| all(r.end_included, eq(r.end, p)) }
    define("finishes", range, range) do |r1, r2|
      all(r1.end_included == r2.end_included, eq(r1.end, r2.end),
          any(lt(r2.start, r1.start), all(eq(r1.start, r2.start), !r1.start_included || r2.start_included)))
    end
    define("finished by", range, point) { |r, p| all(r.end_included, eq(r.end, p)) }
    define("finished by", range, range) do |r1, r2|
      all(r1.end_included == r2.end_included, eq(r1.end, r2.end),
          any(lt(r1.start, r2.start), all(eq(r1.start, r2.start), r1.start_included || !r2.start_included)))
    end
    define("includes", range, point) { |r, p| contains(r, p) }
    define("includes", range, range) { |r1, r2| encloses(r1, r2) }
    define("during", point, range) { |p, r| contains(r, p) }
    define("during", range, range) { |r1, r2| encloses(r2, r1) }
    define("starts", point, range) { |p, r| all(eq(r.start, p), r.start_included) }
    define("starts", range, range) do |r1, r2|
      all(eq(r1.start, r2.start), r1.start_included == r2.start_included,
          any(lt(r1.end, r2.end), all(eq(r1.end, r2.end), !r1.end_included || r2.end_included)))
    end
    define("started by", range, point) { |r, p| all(eq(r.start, p), r.start_included) }
    define("started by", range, range) do |r1, r2|
      all(eq(r1.start, r2.start), r1.start_included == r2.start_included,
          any(lt(r2.end, r1.end), all(eq(r2.end, r1.end), !r2.end_included || r1.end_included)))
    end
    define("coincides", point, point) { |a, b| eq(a, b) }
    define("coincides", range, range) do |r1, r2|
      all(eq(r1.start, r2.start), r1.start_included == r2.start_included,
          eq(r1.end, r2.end), r1.end_included == r2.end_included)
    end
  end
end
