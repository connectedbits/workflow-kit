# frozen_string_literal: true

require "test_helper"

module FEEL
  # `e1 between e2 and e3` is `e1 >= e2 and e1 <= e3` (DMN 1.5 grammar rule
  # 49.b).
  describe "between" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    it "should include both ends" do
      _(evaluate("1 between 1 and 10")).must_equal true
      _(evaluate("5 between 1 and 10")).must_equal true
      _(evaluate("10 between 1 and 10")).must_equal true
      _(evaluate("0 between 1 and 10")).must_equal false
      _(evaluate("11 between 1 and 10")).must_equal false
    end

    it "should compare any ordered values" do
      _(evaluate('"b" between "a" and "c"')).must_equal true
      _(evaluate('date("2018-12-03") between date("2018-12-02") and date("2018-12-04")')).must_equal true
      _(evaluate('duration("P5D") between duration("P2D") and duration("P4D")')).must_equal false
    end

    it "should take arithmetic and names as operands" do
      _(evaluate("x + 1 between 2 * 1 and limit", x: 5, limit: 10)).must_equal true
    end

    it "should be null when a comparison is null, unless the other is false" do
      _(evaluate("null between 1 and 10")).must_be_nil
      _(evaluate("5 between null and 10")).must_be_nil
      _(evaluate("5 between 1 and null")).must_be_nil
      _(evaluate("0 between 1 and null")).must_equal false
      _(evaluate("11 between null and 10")).must_equal false
    end

    it "should combine with and, or and if" do
      _(evaluate("x between 1 and 10 and true", x: 5)).must_equal true
      _(evaluate("x between 1 and 3 or x = 5", x: 5)).must_equal true
      _(evaluate("if x between 1 and 10 then 1 else 2", x: 5)).must_equal 1
      _(evaluate("(x between 1 and 3) = false", x: 5)).must_equal true
    end

    it "should end a multi-word name, which then needs backticks" do
      _(evaluate("`a between b`", "a between b": 7)).must_equal 7
    end
  end
end
