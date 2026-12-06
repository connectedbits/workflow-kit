# frozen_string_literal: true

require "test_helper"

module FEEL
  # Names (DMN 1.5 grammar rules 25 to 30): unicode, context keys with the
  # additional name symbols, and names in scope that contain a keyword or a
  # name symbol.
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

    describe "containing a name symbol" do
      it "should read a name in scope whole" do
        _(evaluate("decision A 2.1 + 1", "decision A 2.1" => 1)).must_equal 2
        _(evaluate("Person.Gender", "Person.Gender" => "M")).must_equal "M"
        _(evaluate("Person's age * 2", "Person's age" => 3)).must_equal 6
      end

      # Each set of names read whole needs its own parser, kept for reuse.
      it "should build no parser for such names the text doesn't use" do
        expression = LiteralExpression.new(text: "a + 1")
        expression.evaluate(a: 1)
        parsers = Parser.instance_variable_get(:@parsers).size
        5.times { |i| _(expression.evaluate(:a => 1, "id-#{i}" => 0, "x.#{i}" => 0)).must_equal 2 }
        _(Parser.instance_variable_get(:@parsers).size).must_equal parsers
      end

      it "should read operators and paths as before when no such name is in scope" do
        _(evaluate("a-b", a: 3, b: 1)).must_equal 2
        _(evaluate("p.x", p: { x: 2 })).must_equal 2
      end
    end

    it "should call a function inside a context by its path" do
      library = { "sum" => ->(a, b) { a + b } }
      _(evaluate("fn library.sum(1, 2)", "fn library" => library)).must_equal 3
      _(evaluate("fn library.sum(b: 1, a: 2)", "fn library" => library)).must_equal 3
      _(evaluate("fn library.missing(1)", "fn library" => library)).must_be_nil
    end
  end
end
