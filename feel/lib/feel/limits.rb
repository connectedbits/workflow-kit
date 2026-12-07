# frozen_string_literal: true

module FEEL
  # Bounds on the work one evaluation may do, so that an expression that runs
  # away (`for x in 1..1000000000 return x`, a function that calls itself
  # without end) fails with an error instead of holding a worker or its
  # memory. See Configuration#max_steps.
  #
  # The count is per fiber (and so per thread), from the outermost
  # evaluation: an expression evaluated inside another, as a DMN business
  # knowledge model called from FEEL, counts toward the same total.
  module Limits
    KEY = :feel_steps

    module_function

    def track
      outer = Thread.current[KEY]
      Thread.current[KEY] = 0 unless outer
      yield
    rescue SystemStackError
      raise EvaluationError, "The expression nests or recurses too deeply to evaluate."
    ensure
      Thread.current[KEY] = nil unless outer
    end

    # Counts `count` steps (an item of a loop or a filter, a function call),
    # raising when the evaluation has taken too many.
    def step(count = 1)
      return unless Thread.current[KEY]

      Thread.current[KEY] = check(count)
    end

    # Raises if `count` more steps would be too many, without taking them:
    # for a list about to be made, whose items count as they are used.
    def check(count)
      steps = Thread.current[KEY] or return
      steps += count
      max = FEEL.config.max_steps
      raise EvaluationError, "The expression took more than #{max} steps (FEEL.config.max_steps)." if max && steps > max

      steps
    end
  end
end
