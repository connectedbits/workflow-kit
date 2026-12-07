# frozen_string_literal: true

require "test_helper"

module FEEL
  # Functions and values from Ruby, as adopters used them.
  describe "Ruby functions and values" do
    after { FEEL.config.functions = {} }

    it "should name a Ruby function that raises, keeping the cause" do
      error = _ { FEEL.evaluate("lookup(1)", variables: { lookup: ->(_) { raise IOError, "down" } }) }.must_raise EvaluationError
      _(error.message).must_equal "Function lookup raised IOError: down"
      _(error.cause).must_be_kind_of IOError

      FEEL.config.functions = { "boom" => -> { raise "no" } }
      _(_ { FEEL.evaluate("boom()") }.must_raise(EvaluationError).message).must_equal "Function boom raised RuntimeError: no"
    end

    it "should call a lambda with keyword parameters, by name or by position" do
      total = ->(price:, quantity: 1) { price * quantity }
      _(FEEL.evaluate("total(price: 2, quantity: 3)", variables: { total: total })).must_equal 6
      _(FEEL.evaluate("total(2, 3)", variables: { total: total })).must_equal 6
      _(FEEL.evaluate("total(price: 2)", variables: { total: total })).must_equal 2
    end

    it "should take functions for one call alone, beside the configured ones" do
      FEEL.config.functions = { "tax" => ->(n) { n * 2 } }
      tenant = { "discount" => ->(n) { n - 1 } }
      _(FEEL.evaluate("discount(tax(10))", functions: tenant)).must_equal 19
      _(FEEL.evaluate("discount(10)")).must_be_nil # another call doesn't see them
      _(FEEL.test(9, "< discount(limit)", variables: { limit: 11 }, functions: tenant)).must_equal true
      _(FEEL.evaluate("f(1)", variables: { f: 5 }, functions: { f: ->(n) { n + 1 } })).must_equal 2
    end

    it "should call a built-in that a variable shares a name with" do
      _(FEEL.evaluate("count([1, 2])", variables: { count: 5 })).must_equal 2
      _(FEEL.evaluate("count + 1", variables: { count: 5 })).must_equal 6
    end

    it "should not list a function's own parameters as free variables" do
      _(LiteralExpression.new(text: "(function(a, b) a + b + c)(1, 2)").free_variables).must_equal ["c"]
    end

    it "should give no text for a Ruby object that isn't a FEEL value" do
      user = Struct.new(:name).new("Ann")
      _(FEEL.evaluate("string(user)", variables: { user: user })).must_be_nil
      _(FEEL.evaluate("string(1)")).must_equal "1"
    end
  end
end
