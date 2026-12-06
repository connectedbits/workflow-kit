# frozen_string_literal: true

require "test_helper"

module FEEL
  # Invocation with named parameters (DMN 1.5 grammar rules 40 and 41), with
  # the built-in functions' parameter names from section 10.3.4.
  describe "named parameters" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    describe "built-in functions" do
      it "should bind arguments by name, in any order" do
        _(evaluate('substring(string: "foobar", start position: 3, length: 2)')).must_equal "ob"
        _(evaluate('substring(length: 2, start position: 3, string: "foobar")')).must_equal "ob"
      end

      it "should allow spaces around the colon and inside names" do
        _(evaluate('substring(string:"foobar", start  position :3, length:2)')).must_equal "ob"
      end

      it "should bind single and multiple parameters" do
        _(evaluate("count(list: [1, 2, 3])")).must_equal 3
        _(evaluate("modulo(dividend: 10, divisor: 4)")).must_equal 2
        _(evaluate('upper case(string: "abc")')).must_equal "ABC"
      end

      # The names pick the signature, and so the overload (DMN TCK 1146).
      it "should call the overload of the signature the names bound to" do
        _(evaluate('context put(context: {x: 1}, key: "y", value: 2)')).must_equal({ "x" => 1, "y" => 2 })
        _(evaluate('context put(context: {x: 1, y: {a: 0}}, keys: ["y", "a"], value: 2)')).must_equal({ "x" => 1, "y" => { "a" => 2 } })
        _(evaluate('context put(context: {x: 1, y: {a: 0}}, key: ["y", "a"], value: 2)')).must_be_nil
        # A single value for a list parameter is a list of one (10.3.2.9.4).
        _(evaluate('context put(context: {x: 1}, keys: "y", value: 2)')).must_equal({ "x" => 1, "y" => 2 })
      end

      it "should be null for a name the function doesn't have" do
        _(evaluate("count(items: [1, 2, 3])")).must_be_nil
        _(evaluate("modulo(dividend: 10)")).must_be_nil
      end

      it "should raise for a name the function doesn't have in strict mode" do
        FEEL.config.strict = true
        error = _ { evaluate("count(items: [1, 2, 3])") }.must_raise EvaluationError
        _(error.message).must_include "count has no parameters named items"
      ensure
        FEEL.config.strict = false
      end

      it "should bind the temporal conversion functions" do
        _(evaluate('date(from: "2012-12-25")')).must_equal Date.new(2012, 12, 25)
        _(evaluate('duration(from: "P1Y")')).must_equal Duration.parse("P1Y")
        _(evaluate('date and time(from: "2012-12-24T23:59:00")').day).must_equal 24
      end

      it "should access a path on the result" do
        _(evaluate('date(from: "2012-12-25").year')).must_equal 2012
      end
    end

    describe "functions from Ruby" do
      before { @functions = FEEL.config.functions }
      after { FEEL.config.functions = @functions }

      it "should name parameters after the Ruby ones, with _ as a space" do
        FEEL.configure { |config| config.functions = { "greet" => ->(first_name, greeting = "Hi") { "#{greeting} #{first_name}" } } }
        _(evaluate('greet(first name: "Ann")')).must_equal "Hi Ann"
        _(evaluate('greet(greeting: "Yo", first name: "Ann")')).must_equal "Yo Ann"
        _(evaluate('greet(last name: "Lee")')).must_be_nil
      end

      it "should bind functions passed as variables" do
        _(evaluate("f(x: 2)", f: ->(x) { x * 10 })).must_equal 20
      end
    end

    describe :parameters do
      it "should leave out optional arguments not given, so the function's defaults apply" do
        _(Parameters.bind([%w[a b? c?]], { "a" => 1 })).must_equal [1]
        _(Parameters.bind([%w[a b? c?]], { "a" => 1, "c" => 3 })).must_equal [1, nil, 3]
      end

      it "should pick the signature that fits the names" do
        signatures = [%w[from], %w[year month day]]
        _(Parameters.bind(signatures, { "from" => "x" })).must_equal ["x"]
        _(Parameters.bind(signatures, { "day" => 3, "month" => 2, "year" => 1 })).must_equal [1, 2, 3]
        _(Parameters.bind(signatures, { "year" => 1 })).must_be_nil
      end
    end
  end
end
