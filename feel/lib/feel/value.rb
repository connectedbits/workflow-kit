# frozen_string_literal: true

module FEEL
  # Values crossing between Ruby and FEEL: what Ruby gives an expression,
  # and what an expression gives back.
  module Value
    # Matches an ActiveSupport::Duration, when the app has ActiveSupport.
    ACTIVE_SUPPORT_DURATION = ->(value) { defined?(ActiveSupport::Duration) ? value.is_a?(ActiveSupport::Duration) : false }

    module_function

    # A value for Ruby, also inside lists and contexts: a BigDecimal is an
    # Integer when whole, otherwise a Float; a date a Date. A date and time,
    # a duration and a time of day stay FEEL's own, unless
    # FEEL.config.ruby_values is :active_support: then a date and time is a
    # DateTime, or a TimeWithZone when it has a zone ID, and a duration an
    # ActiveSupport::Duration.
    def to_ruby(value)
      case value
      when BigDecimal then value.frac.zero? ? value.to_i : value.to_f
      when Array then value.map { |item| to_ruby(item) }
      when Hash then value.transform_values { |item| to_ruby(item) }
      when FEEL::Range then value.map_endpoints { |endpoint| to_ruby(endpoint) }
      when FEEL::Function then function_to_ruby(value)
      when FEEL::DateAndTime, FEEL::Duration then FEEL.config.ruby_values == :active_support ? value.to_active_support : value
      else value
      end
    end

    # A value from Ruby, also inside lists and contexts: a Float or Rational
    # is a decimal as arithmetic leaves it (see Number.result), NaN and
    # infinity null; a Ruby range is a FEEL::Range, a proc a function, and a
    # Ruby Time, DateTime, TimeWithZone or ActiveSupport::Duration a FEEL
    # temporal value, the duration of the kind its parts make.
    def from_ruby(value)
      case value
      when Float, Rational then Number.result(value)
      when Proc then function_from_ruby(value)
      when ::Range then FEEL::Range.from_ruby(value).map_endpoints { |endpoint| from_ruby(endpoint) }
      when Hash then value.to_h { |key, item| [key.is_a?(Symbol) ? key.to_s : key, from_ruby(item)] } # a context's names are Strings
      when Array then value.map { |item| from_ruby(item) }
      when ::Time, ::DateTime then DateAndTime.from_ruby(value) # a TimeWithZone is a Time
      when ACTIVE_SUPPORT_DURATION then Duration.from_ruby(value)
      else value
      end
    end

    # A function supplied from Ruby, called with Ruby values (see to_ruby).
    def function_from_ruby(function)
      return function unless function.respond_to?(:call)

      wrapper = ->(*args) { from_ruby(function.call(*args.map { |arg| to_ruby(arg) })) }
      # Its parameters name the arguments of a call with named ones.
      wrapper.define_singleton_method(:feel_parameters) { function.parameters }
      wrapper
    end

    # A FEEL function for Ruby, whose results are Ruby values.
    def function_to_ruby(function)
      wrapper = ->(*args) { to_ruby(function.call(*args)) }
      wrapper.define_singleton_method(:feel_signatures) { function.feel_signatures }
      wrapper
    end
  end
end
