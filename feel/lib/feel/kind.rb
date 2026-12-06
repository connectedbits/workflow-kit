# frozen_string_literal: true

module FEEL
  # The kind of a FEEL value: which of DMN 1.5's types (section 10.3.2.9)
  # it is, the one place that tells. Arithmetic, equality, `instance of`,
  # the built-ins' parameter checks and ranges all ask here.
  module Kind
    # The type names FEEL writes, for those that are kinds of value.
    NAMES = {
      "number"                    => :number,
      "string"                    => :string,
      "boolean"                   => :boolean,
      "date"                      => :date,
      "time"                      => :time,
      "date and time"             => :date_and_time,
      "days and time duration"    => :days_and_time_duration,
      "years and months duration" => :years_and_months_duration,
    }.freeze

    DURATIONS = %i[days_and_time_duration years_and_months_duration].freeze

    module_function

    # :null, :boolean, :number, :string, :date, :time, :date_and_time,
    # :days_and_time_duration, :years_and_months_duration, :list, :context,
    # :range or :function; nil for a value FEEL doesn't know.
    def of(value)
      case value
      when nil then :null
      when true, false then :boolean
      when Duration then value.years_months? ? :years_and_months_duration : :days_and_time_duration
      when Value::ACTIVE_SUPPORT_DURATION then nil # converted on the way in (see Value.from_ruby)
      when Numeric then :number
      when String then :string
      when DateAndTime then :date_and_time
      when Date then :date
      when TimeOfDay then :time
      when Array then :list
      when Hash then :context
      when FEEL::Range then :range
      else :function if value.respond_to?(:call)
      end
    end

    def duration?(value)
      DURATIONS.include?(of(value))
    end
  end
end
