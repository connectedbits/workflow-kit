# frozen_string_literal: true

require "bigdecimal"

module FEEL
  # FEEL numbers are decimals: DMN 1.5 maps them to IEEE 754-2008 decimal128,
  # 34 significant digits. Inside an expression we keep a whole number as an
  # Integer and any other as a BigDecimal rounded to 34 significant digits, so
  # `0.1 + 0.2 = 0.3` and `7 / 2` is 3.5. FEEL::Value converts them for Ruby:
  # Integer when whole, otherwise Float.
  module Number
    PRECISION = 34

    # decimal128 holds numbers up to 9.999...E6144: BigDecimal#exponent counts
    # the digits before the decimal point, so 6145 at most.
    MAX_EXPONENT = 6145

    # Nor any nearer zero than 1E-6176 (exponent -6175): smaller ones
    # underflow to zero, as in decimal128, rather than making BigDecimal
    # add a billion digits to 1 for 1e-999999999 + 1.
    MIN_EXPONENT = -6175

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
      return 0 if number.zero? || number.exponent < MIN_EXPONENT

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

    # A number as text, e.g. "3.5" rather than BigDecimal's "0.35e1".
    def to_text(number)
      number = decimal(number)
      return number.to_s if number.is_a?(Integer)

      text = number.to_s("F")
      text.end_with?(".0") ? text.delete_suffix(".0") : text
    end
  end
end
