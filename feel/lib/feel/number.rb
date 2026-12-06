# frozen_string_literal: true

require "bigdecimal"

module FEEL
  # FEEL numbers are decimals: DMN 1.5 maps them to IEEE 754-2008 decimal128,
  # 34 significant digits. Inside an expression we keep a whole number as an
  # Integer and any other as a BigDecimal rounded to 34 significant digits, so
  # `0.1 + 0.2 = 0.3` and `7 / 2` is 3.5. The result of an evaluation, and the
  # arguments given to functions supplied from Ruby, are converted back with
  # `external`: Integer when whole, otherwise Float.
  module Number
    PRECISION = 34

    # decimal128 holds numbers up to 9.999...E6144: BigDecimal#exponent counts
    # the digits before the decimal point, so 6145 at most.
    MAX_EXPONENT = 6145

    # 10**34: an Integer this big has more digits than decimal128 keeps.
    INTEGER_LIMIT = 10**PRECISION

    module_function

    # A number as an Integer or a BigDecimal, for exact arithmetic, or nil
    # when it has no decimal value (NaN, infinity, a complex number).
    def decimal(number)
      case number
      when Integer, BigDecimal then number
      # Float#to_s is the shortest text that reads back as the same Float,
      # so 0.1 becomes 0.1 rather than 0.1000000000000000055511151231257827.
      when Float then BigDecimal(number.to_s) if number.finite?
      when Rational then BigDecimal(number, PRECISION + 5)
      end
    end

    # The value of an arithmetic result as FEEL keeps it: rounded half even to
    # 34 significant digits, an Integer when whole, nil when out of range.
    def result(number)
      number = decimal(number)
      return number if number.nil? || (number.is_a?(Integer) && number.abs < INTEGER_LIMIT)

      number = BigDecimal(number) if number.is_a?(Integer)
      return unless number.finite?
      return 0 if number.zero?

      number = number.round(PRECISION - number.exponent, :half_even)
      return if number.exponent > MAX_EXPONENT

      number.frac.zero? ? number.to_i : number
    end

    def add(left, right)
      result(decimal(left) + decimal(right))
    end

    def subtract(left, right)
      result(decimal(left) - decimal(right))
    end

    def multiply(left, right)
      result(decimal(left) * decimal(right))
    end

    # nil for a division by zero (DMN 1.5 Table 59).
    def divide(left, right)
      left = decimal(left)
      right = decimal(right)
      return if left.nil? || right.nil? || right.zero?
      return left / right if left.is_a?(Integer) && right.is_a?(Integer) && (left % right).zero?

      # A few guard digits, so that result rounds half even from the quotient.
      result(BigDecimal(left).div(BigDecimal(right), PRECISION + 5))
    end

    # BigDecimal#power with a precision costs little even for a huge exponent,
    # and an out-of-range result is nil, so `10 ** 999999999` is null rather
    # than a billion-digit Integer.
    def power(base, exponent)
      base = decimal(base)
      exponent = decimal(exponent)
      return if base.nil? || exponent.nil?
      return if base.zero? && exponent.negative?

      exponent = exponent.to_i if exponent.is_a?(BigDecimal) && exponent.frac.zero?
      result(BigDecimal(base).power(exponent, PRECISION + 5))
    rescue Math::DomainError, FloatDomainError
      # A negative base with a fractional exponent has no decimal value.
      nil
    end

    def negate(number)
      result(-decimal(number))
    end

    # A value for Ruby: BigDecimals, also inside lists and contexts, become an
    # Integer when whole, otherwise a Float.
    def external(value)
      case value
      when BigDecimal then value.frac.zero? ? value.to_i : value.to_f
      when Array then value.map { |item| external(item) }
      when Hash then value.transform_values { |item| external(item) }
      when FEEL::Range then value.map_endpoints { |endpoint| external(endpoint) }
      when FEEL::Function then external_results(value)
      when FEEL::DateAndTime, FEEL::Duration then value.to_ruby
      else value
      end
    end

    # A value from Ruby, also inside lists and contexts: a Float or Rational
    # is a decimal as arithmetic leaves it (see result), NaN and infinity
    # null; a Ruby range is a FEEL::Range, a proc a function, and a Ruby
    # Time, DateTime, TimeWithZone or ActiveSupport::Duration a FEEL
    # temporal value (see FEEL::Temporal).
    def internal(value)
      case value
      when Float, Rational then result(value)
      when Proc then external_function(value)
      when ::Range then FEEL::Range.from_ruby(value).map_endpoints { |endpoint| internal(endpoint) }
      when Hash then value.transform_values { |item| internal(item) }
      when Array then value.map { |item| internal(item) }
      else Temporal.internal(value)
      end
    end

    # A function supplied from Ruby, called with external arguments.
    def external_function(function)
      return function unless function.respond_to?(:call)

      wrapper = ->(*args) { internal(function.call(*args.map { |arg| external(arg) })) }
      # Its parameters name the arguments of a call with named ones.
      wrapper.define_singleton_method(:feel_parameters) { function.parameters }
      wrapper
    end

    # A FEEL function for Ruby, whose results are external values.
    def external_results(function)
      wrapper = ->(*args) { external(function.call(*args)) }
      wrapper.define_singleton_method(:feel_signatures) { function.feel_signatures }
      wrapper
    end

    # A number as text, e.g. "3.5" rather than BigDecimal's "0.35e1".
    def to_text(number)
      number = decimal(number)
      return number.to_s if number.is_a?(Integer)

      text = number.to_s("F")
      text.end_with?(".0") ? text.delete_suffix(".0") : text
    end
  end
end
