# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.8 Temporal built-in functions
    define("day of year", :date, &:yday)
    define("day of week", :date) { |date| date.strftime("%A") }
    define("month of year", :date) { |date| date.strftime("%B") }
    define("week of year", :date, &:cweek)

    # 10.3.4.6 Date and time functions: whether two values are the same element
    # of FEEL's domain: of the same type, and for dates and times with the
    # same offset or zone.
    define("is", :any, [:opt, :any]) do |value1, value2 = nil|
      case value1
      when DateAndTime, TimeOfDay, Duration then value1.same?(value2)
      else feel_type(value1) == feel_type(value2) && value1 == value2
      end
    end
  end
end
