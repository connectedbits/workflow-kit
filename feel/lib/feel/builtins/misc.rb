# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.2 Boolean function
    define("not", :any) { |negand| [true, false].include?(negand) ? !negand : nil }

    # Not in the spec: Camunda's. False for null, as for a variable or a
    # property that doesn't exist, which strict mode lets it test too (see
    # AST::FunctionInvocation).
    define("is defined", :any) { |value| !value.nil? }
    define("get or else", :any, :any) { |value, default| value.nil? ? default : value }

    # 10.3.4.11 Miscellaneous functions
    define("now") { DateAndTime.from_ruby(FEEL.now.to_datetime) }
    define("today") { FEEL.now.to_date }
  end
end
