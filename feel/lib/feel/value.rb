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

    # A value from Ruby, also inside lists and contexts: a Float, Rational
    # or BigDecimal is a decimal as arithmetic leaves it (see Number.result), NaN and
    # infinity null; a Ruby range is a FEEL::Range, a proc a function, and a
    # Ruby Time, DateTime, TimeWithZone or ActiveSupport::Duration a FEEL
    # temporal value, the duration of the kind its parts make.
    def from_ruby(value)
      case value
      when Float, Rational, BigDecimal then Number.result(value)
      when Proc then function_from_ruby(value)
      when ::Range then FEEL::Range.from_ruby(value).map_endpoints { |endpoint| from_ruby(endpoint) }
      when Hash # a context's names are Strings
        value.to_h do |key, item|
          key = key.to_s if key.is_a?(Symbol)
          [key, item.is_a?(Proc) ? function_from_ruby(item, key) : from_ruby(item)]
        end
      when Array then value.map { |item| from_ruby(item) }
      when ::Time, ::DateTime then DateAndTime.from_ruby(value) # a TimeWithZone is a Time
      when ACTIVE_SUPPORT_DURATION then Duration.from_ruby(value)
      else value
      end
    end

    # A function supplied from Ruby, called with Ruby values (see to_ruby).
    # An error it raises is a FEEL::EvaluationError naming it, the cause kept.
    def function_from_ruby(function, name = nil)
      return function unless function.respond_to?(:call)

      parameters = function.parameters
      keywords = parameters.filter_map { |kind, name| name if %i[keyreq key].include?(kind) }
      positional = parameters.count { |kind, _| %i[req opt].include?(kind) }
      wrapper = lambda do |*args|
        args = args.map { |arg| to_ruby(arg) }
        # A Ruby keyword parameter takes the argument in its place, in order,
        # after the positional ones; one left out keeps its default.
        given = args.drop(positional).first(keywords.size)
        kwargs = keywords.first(given.size).zip(given).to_h
        result = begin
          kwargs.empty? ? function.call(*args) : function.call(*args.first(positional), **kwargs)
        rescue StandardError => e
          raise EvaluationError, "#{name ? "Function #{name}" : "A Ruby function"} raised #{e.class}: #{e.message}"
        end
        from_ruby(result)
      end
      # Its parameters name the arguments of a call with named ones, keyword
      # parameters among them.
      feel_parameters = parameters.map do |kind, name|
        case kind
        when :keyreq then [:req, name]
        when :key then [:opt, name]
        else [kind, name]
        end
      end
      wrapper.define_singleton_method(:feel_parameters) { feel_parameters }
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
