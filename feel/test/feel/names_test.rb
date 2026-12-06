# frozen_string_literal: true

require "test_helper"

module FEEL
  # Names (DMN 1.5 grammar rules 25 to 30): unicode, context keys with the
  # additional name symbols, and names in scope that contain a keyword.
  describe "names" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    it "should take unicode, including the supplementary planes and the middle dot" do
      _(evaluate('{🐎: "😀"}.🐎')).must_equal "😀"
      _(evaluate("𝑥 + 1", "𝑥": 1)).must_equal 2
      _(evaluate("x·y + 1", "x·y": 1)).must_equal 2
    end

    it "should take the additional name symbols in a context key" do
      _(evaluate('{foo+bar: "foo"}')).must_equal({ "foo+bar" => "foo" })
      _(evaluate("{a.b/c-d*e: 1}")).must_equal({ "a.b/c-d*e" => 1 })
      _(evaluate("{a: 1, b: a - 1}.b")).must_equal 0
    end

    describe "containing a keyword" do
      it "should read a name in scope whole" do
        _(evaluate("every i in values in a list satisfies even(i)", "values in a list" => [2, 4])).must_equal true
        _(evaluate("for d in days in weekend return d", "days in weekend": %w[sat sun])).must_equal %w[sat sun]
        _(evaluate("limit in eur * 2", "limit in eur": 5)).must_equal 10
      end

      it "should read the keyword when no such name is in scope" do
        _(evaluate("a or b", a: true, b: false)).must_equal true
        _(evaluate("a or b", "a or b": 5, a: true, b: false)).must_equal 5
      end

      it "should read a name in scope whole in unary tests" do
        _(FEEL.test(3, "< limit in eur", variables: { "limit in eur": 5 })).must_equal true
      end
    end
  end
end
