# frozen_string_literal: true

require "test_helper"

module FEEL
  # User-defined functions, `function(a, b: number) a + b` (DMN 1.5 grammar
  # rules 55 and 56, section 10.3.2.13.2), and invoking any expression.
  describe "function definitions" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    it "should invoke a function literal" do
      _(evaluate("(function(a) a + 1)(2)")).must_equal 3
      _(evaluate('(function() "foo")()')).must_equal "foo"
      _(evaluate("(function(a, b) a * b)(3, 4)")).must_equal 12
      _(evaluate("-(function(a) a)(10)")).must_equal(-10)
    end

    it "should take named arguments" do
      _(evaluate("(function(a, b) a - b)(b: 1, a: 5)")).must_equal 4
      _(evaluate("(function(a, b) a - b)(c: 1)")).must_be_nil
    end

    it "should be null for arguments that don't conform" do
      _(evaluate("(function(a: number) a)(3)")).must_equal 3
      _(evaluate('(function(a: number) a)("x")')).must_be_nil
      _(evaluate("(function(a: number) a)(null)")).must_be_nil
      _(evaluate("(function(a) a)(1, 2)")).must_be_nil
    end

    it "should convert arguments to the parameters' types" do
      _(evaluate("(function(a: number) a)([3])")).must_equal 3
      _(evaluate("(function(a: list<number>) a)(3)")).must_equal [3]
      _(evaluate('(function(a: date and time) a)(date("2000-01-02"))')).must_equal DateTime.new(2000, 1, 2)
      _(evaluate("(function(a: number) a)([3, 4])")).must_be_nil
    end

    it "should close over the scope it's defined in" do
      _(evaluate("{f: function(x) x * n, r: f(4)}.r", n: 3)).must_equal 12
      _(evaluate("(function(a) function(b) a + b)(1)(2)")).must_equal 3
    end

    it "should be a value to pass, list and check" do
      _(evaluate("for g in [function(x) x + 1, function(x) x * 10] return g(2)")).must_equal [3, 20]
      _(evaluate('(function() "foo") instance of function<>->Any')).must_equal true
      _(evaluate('(function() "foo") instance of number')).must_equal false
    end

    it "should invoke the result of any expression" do
      _(evaluate("f(2)(3)", f: ->(a) { ->(b) { a * b } })).must_equal 6
      _(evaluate("l[1](5)", l: [->(v) { v + 1 }])).must_equal 6
      _(evaluate("x(2)", x: 1)).must_be_nil
    end

    it "should be callable from Ruby, with Ruby results" do
      function = evaluate("function(a, b) a / b")
      _(function.call(1, 4)).must_equal 0.25
      _(function.call(1, 4)).must_be_instance_of Float
    end
  end
end
