# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.5 Numeric functions
    define("decimal", :number, :number) { |n, scale| round(n, scale, :half_even) }
    define("floor", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :floor) }
    define("ceiling", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :ceiling) }
    define("round up", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :up) }
    define("round down", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :down) }
    define("round half up", :number, :number) { |n, scale| round(n, scale, :half_up) }
    define("round half down", :number, :number) { |n, scale| round(n, scale, :half_down) }
    define("abs", :number_or_duration) do |n|
      number?(n) ? Number.result(big(n).abs) : n.abs
    end
    define("modulo", :number, :number) do |dividend, divisor|
      next nil if divisor.zero?

      Number.result(big(dividend).modulo(big(divisor)))
    end
    define("sqrt", :number) do |n|
      n.negative? ? nil : Number.result(big(n).sqrt(Number::PRECISION + 5))
    end
    define("log", :number) do |n|
      n.positive? ? Number.result(BigMath.log(big(n), Number::PRECISION + 5)) : nil
    end
    define("exp", :number) { |n| Number.result(BigMath.exp(big(n), Number::PRECISION + 5)) }
    define("odd", :integer) { |n| n.to_i.odd? }
    define("even", :integer) { |n| n.to_i.even? }
    # Not in the spec.
    define("random number", :number) { |n| rand(n.to_i) }
  end
end
