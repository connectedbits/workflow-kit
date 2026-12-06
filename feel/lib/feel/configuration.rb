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

    def initialize
      @functions = HashWithIndifferentAccess.new
      @strict = false
      @ruby_values = :feel
    end

    def ruby_values=(kind)
      raise ArgumentError, "ruby_values is one of #{RUBY_VALUES.join(", ")}, not #{kind.inspect}" unless RUBY_VALUES.include?(kind)

      @ruby_values = kind
    end
  end
end
