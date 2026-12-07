# frozen_string_literal: true

module FEEL
  class Configuration
    RUBY_VALUES = %i[feel active_support].freeze

    attr_accessor :functions, :strict
    # What a date and time or a duration is for Ruby: :feel, FEEL's own
    # DateAndTime and Duration (see their to_time, to_seconds, ...), or
    # :active_support, a DateTime or TimeWithZone and an
    # ActiveSupport::Duration, for an app that has ActiveSupport.
    attr_reader :ruby_values

    # How many parsed expressions to keep, shared by every thread (see
    # Parser.parse); 0 keeps none.
    attr_accessor :parse_cache_size

    # Bounds on an expression, so one that runs away fails instead of holding
    # a worker (see Limits); nil for none. `max_steps` is per evaluation:
    # each item of a `for`, a filter, `some`/`every` or a range, and each
    # function call, is a step; a million take about a second. `max_length`
    # is the longest text parsed, in characters. `max_size` is the longest
    # text (in characters) or list (in items) an expression may make, as by
    # `+` or a function. Raise SyntaxError for max_length, EvaluationError
    # for the others.
    attr_accessor :max_steps, :max_length, :max_size

    # The longest, in seconds, a regular expression of `matches`, `replace`,
    # `split` or `extract` may take to match, so that a pattern like
    # "^(a*)*$" can't hold a worker; it raises EvaluationError. Needs Ruby
    # 3.2 or later (Regexp timeouts); nil for none.
    attr_accessor :regexp_timeout

    # What `now()` and `today()` read, and BPMN's timers: anything that
    # answers `call` with a Time (`-> { simulated_time }`). nil, the
    # default, is the system clock (ActiveSupport's Time.current, with it).
    attr_accessor :clock

    def initialize
      @functions = {}
      @strict = false
      @ruby_values = :feel
      @parse_cache_size = 1_000
      @max_steps = 1_000_000
      @max_length = 100_000
      @max_size = 10_000_000
      @regexp_timeout = 1.0
    end

    def ruby_values=(kind)
      raise ArgumentError, "ruby_values is one of #{RUBY_VALUES.join(", ")}, not #{kind.inspect}" unless RUBY_VALUES.include?(kind)

      @ruby_values = kind
    end
  end
end
