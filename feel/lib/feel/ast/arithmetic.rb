# frozen_string_literal: true

module FEEL
  module AST
    # Type-checked arithmetic. DMN 1.5 Tables 57 and 59: "if input values are
    # not of the listed types, the result is null." Each operator only runs on
    # the operand type pairs those tables list and returns nil for any other.
    module Arithmetic
      module_function

      # The kind of a value (see FEEL::Kind), with both kinds of duration as
      # :duration: the tables below check that durations match where it
      # matters.
      def type_of(value)
        Kind.duration?(value) ? :duration : Kind.of(value)
      end

      # DMN 1.5 Table 57.
      def add(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number] then Number.add(left, right)
        when [:string, :string] then Limits.size(left.length + right.length, "characters") && left + right
        when [:duration, :duration] then combine(left, right) { |a, b| Number.add(a, b) }
        when [:date, :duration], [:date_and_time, :duration], [:time, :duration] then shift(left, right)
        when [:duration, :date], [:duration, :date_and_time], [:duration, :time] then shift(right, left)
        end
      end

      def subtract(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number] then Number.subtract(left, right)
        when [:duration, :duration] then combine(left, right) { |a, b| Number.subtract(a, b) }
        when [:date, :duration], [:date_and_time, :duration], [:time, :duration] then shift(left, -right)
        when [:date, :date] then Duration.days_time((left - right).to_i * 86_400)
        when [:date, :date_and_time], [:date_and_time, :date], [:date_and_time, :date_and_time]
          date_time(left).minus(date_time(right))
        when [:time, :time] then left.minus(right)
        end
      end

      # Durations of the same kind, combined by their values.
      def combine(left, right)
        left.with_value(yield(left.value, right.value)) if left.kind == right.kind
      end

      # A date, date and time, or time moved by a duration. A date stays a
      # date; a time can't move by years and months.
      def shift(value, duration)
        case value
        when Date then DateAndTime.new(value, TimeOfDay.new(0, 0, 0)).plus(duration)&.date
        when DateAndTime then value.plus(duration)
        when TimeOfDay then value.plus(duration) if duration.days_time?
        end
      end

      def date_time(value)
        value.is_a?(DateAndTime) ? value : DateAndTime.utc_midnight(value)
      end

      def multiply(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number] then Number.multiply(left, right)
        when [:duration, :number] then scale(left, Number.multiply(left.value, right))
        when [:number, :duration] then scale(right, Number.multiply(right.value, left))
        end
      end

      def divide(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number] then Number.divide(left, right)
        when [:duration, :duration] then Number.divide(left.value, right.value) if left.kind == right.kind
        when [:duration, :number]
          value = Number.divide(left.value, right)
          scale(left, value) unless value.nil?
        end
      end

      # A duration of the same kind with the value: years and months rounded
      # to whole months, half toward positive infinity, as the TCK expects
      # (0100-arithmetic, P1Y11M * -2.5 is -P4Y9M).
      def scale(duration, value)
        return if value.nil?

        value = (BigDecimal(Number.decimal(value)) + BigDecimal("0.5")).floor if duration.years_months?
        duration.with_value(value)
      end

      # DMN 1.5 Table 60: the base is a number and the exponent a number in
      # [-999,999,999..999,999,999].
      def power(base, exponent)
        return unless type_of(base) == :number && type_of(exponent) == :number
        return unless exponent.between?(-999_999_999, 999_999_999)

        Number.power(base, exponent)
      end

      # DMN 1.5 Table 62: -e is e * -1, so it applies to numbers and durations.
      def negate(value)
        case type_of(value)
        when :number then Number.negate(value)
        when :duration then -value
        end
      end
    end

    class AdditiveOperation < Node
      attr_reader :head, :ops

      def initialize(head, ops)
        @head = head
        @ops = ops
      end

      def children
        [head] + ops.map(&:last)
      end

      def eval(context = {})
        result = @head.eval(context)
        @ops.each do |op, operand_node|
          operand = operand_node.eval(context)
          result = op == "+" ? Arithmetic.add(result, operand) : Arithmetic.subtract(result, operand)
          return nil if result.nil?
        end
        result
      end
    end

    class MultiplicativeOperation < Node
      attr_reader :head, :ops

      def initialize(head, ops)
        @head = head
        @ops = ops
      end

      def children
        [head] + ops.map(&:last)
      end

      def eval(context = {})
        result = @head.eval(context)
        @ops.each do |op, operand_node|
          operand = operand_node.eval(context)
          result = op.start_with?("*") ? Arithmetic.multiply(result, operand) : Arithmetic.divide(result, operand)
          return nil if result.nil?
        end
        result
      end
    end

    class Exponentiation < Node
      attr_reader :base, :exponent

      def initialize(base, exponent)
        @base = base
        @exponent = exponent
      end

      def children
        [base, exponent]
      end

      def eval(context = {})
        Arithmetic.power(@base.eval(context), @exponent.eval(context))
      end
    end

    class ArithmeticNegation < Node
      attr_reader :expression

      def initialize(expression)
        @expression = expression
      end

      def children
        [expression]
      end

      def eval(context = {})
        Arithmetic.negate(@expression.eval(context))
      end
    end
  end
end
