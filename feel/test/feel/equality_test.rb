# frozen_string_literal: true

require "test_helper"

module FEEL
  # Equality (DMN 1.5 Tables 52 and 53).
  describe "equality" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    it "should be null for values of different kinds" do
      ['100 = "100"', "true = 1", "[] = 0", "{} = []", 'date("2018-12-07") = 100',
       'duration("P0D") = 0', 'duration("P1Y") = duration("P365D")',
       'date("2018-12-07") = date and time("2018-12-07T00:00:00Z")'].each do |text|
        _(evaluate(text)).must_be_nil text
      end
      _(evaluate('100 != "100"')).must_be_nil
    end

    it "should compare null only with null" do
      _(evaluate("null = null")).must_equal true
      _(evaluate("null = 1")).must_equal false
      _(evaluate("1 != null")).must_equal true
    end

    it "should compare numbers by value and durations of a kind by length" do
      _(evaluate("1 = 1.0")).must_equal true
      _(evaluate('duration("P1Y") = duration("P12M")')).must_equal true
      _(evaluate('duration("P1D") = duration("PT24H")')).must_equal true
    end

    it "should compare lists item by item" do
      _(evaluate("[1, 2] = [1, 2]")).must_equal true
      _(evaluate("[1, 2] = [1, 2, 3]")).must_equal false
      _(evaluate("[1, 2] = [1, 3]")).must_equal false
      _(evaluate('[1, 2] = [1, "2"]')).must_be_nil
      _(evaluate('[1, 2] = ["1", 3]')).must_equal false
      _(evaluate("[[1], null] = [[1], null]")).must_equal true
    end

    it "should compare contexts by keys and values" do
      _(evaluate("{a: 1, b: 2} = {b: 2, a: 1}")).must_equal true
      _(evaluate("{a: 1} = {a: 1, b: 2}")).must_equal false
      _(evaluate('{a: 1} = {a: "1"}')).must_be_nil
      _(evaluate("c = {a: 1}", c: { a: 1 })).must_equal true
    end

    it "should test null with in, as with =" do
      _(evaluate("null in [null]")).must_equal true
      _(evaluate("null in [1]")).must_equal false
      _(evaluate("null in (null, 1)")).must_equal true
      _(evaluate("null in [1..10]")).must_be_nil
      _(evaluate('"1" in [1, 2]')).must_equal false
    end

    it "should not match a unary test of another kind" do
      _(FEEL.test(100, '"100"')).must_equal false
      _(FEEL.test(100, '"100", 100')).must_equal true
      _(FEEL.test("a", "= 1")).must_equal false
      _(FEEL.test([1, 2], "[1, 2]")).must_equal true
    end
  end
end
