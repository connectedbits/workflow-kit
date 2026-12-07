# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.1 Conversion functions
    # A Ruby object that isn't a FEEL value has no FEEL text: null, rather
    # than its inspect, which could show what an expression shouldn't see.
    define("string", :not_null) do |from|
      next nil unless Kind.of(from)

      from.is_a?(String) ? from : text(from)
    end
    define("number", :string, [:opt, :string_or_null], [:opt, :string_or_null]) do |from, grouping = nil, decimal = nil|
      next nil unless [nil, " ", ",", "."].include?(grouping) && [nil, ".", ","].include?(decimal)
      next nil if grouping && grouping == decimal

      text = grouping ? from.delete(grouping) : from
      text = text.tr(decimal, ".") if decimal
      next nil unless text.match?(/\A-?(\d+(\.\d+)?|\.\d+)([eE][+-]?\d+)?\z/)

      Number.result(BigDecimal(text))
    end
    define("range", :string) { |from| parse_range(from) }

    # 10.3.4.1 Conversion functions: temporal values. A string must be in
    # the form of the literal; other values must be valid dates and times.
    define("date", :string) { |from| Temporal.parse_date(from) }
    define("date", :not_null) do |from|
      case from
      when DateAndTime then from.date
      when Date then from
      end
    end
    define("date", :integer, :integer, :integer) { |year, month, day| Temporal.date(year, month, day) }

    define("date and time", :string) { |from| DateAndTime.parse(from) }
    define("date and time", :not_null) { |from| from if from.is_a?(DateAndTime) }
    define("date and time", :not_null, :not_null) do |date, time|
      date = date.date if date.is_a?(DateAndTime)
      DateAndTime.new(date, time) if date.is_a?(Date) && time.is_a?(TimeOfDay)
    end

    define("time", :string) { |from| TimeOfDay.parse(from) }
    define("time", :not_null) do |from|
      case from
      when DateAndTime then from.time
      when TimeOfDay then from
      # A date counts as UTC midnight (DMN 1.5 section 10.3.2.3.5).
      when Date then DateAndTime.utc_midnight(from).time
      end
    end
    define("time", :integer, :integer, :number, [:opt, :any]) do |hour, minute, second, offset = nil|
      next nil unless offset.nil? || (offset.is_a?(Duration) && offset.days_time? && offset.value.abs <= 14 * 3600)
      next nil unless hour.between?(0, 23) && minute.between?(0, 59) && second >= 0 && second < 60

      TimeOfDay.new(hour.to_i, minute.to_i, second, offset&.value&.to_i)
    end

    define("duration", :string) { |from| Duration.parse(from) }
    # Not in the spec: the days from one date to another.
    define("duration", :not_null, :not_null) do |from, to|
      from, to = [from, to].map { |value| value.is_a?(String) ? Temporal.parse_date(value) : value }
      AST::Arithmetic.subtract(to, from) if from.is_a?(Date) && to.is_a?(Date)
    end
    define("years and months duration", :not_null, :not_null) do |from, to|
      next nil unless [from, to].all? { |value| value.is_a?(Date) || value.is_a?(DateAndTime) }

      Duration.years_months(Temporal.months_between(from, to))
    end
  end
end
