# frozen_string_literal: true

require "test_helper"

module FEEL
  describe AST::TypeExpression do
    # Types by name, as DMN's item definitions give them.
    let(:types) do
      named = {
        "tNumbers" => AST::TypeExpression.list(AST::TypeExpression.named("number")),
        "tPair"    => AST::TypeExpression.context([["a", AST::TypeExpression.named("string")], ["b", AST::TypeExpression.named("tNumbers")]]),
      }
      Object.new.tap { |resolver| resolver.define_singleton_method(:type) { |name| named[name] } }
    end

    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables.merge(TYPES => types))
    end

    it "should look up names it doesn't know in the types in scope" do
      _(evaluate("[1, 2] instance of tNumbers")).must_equal true
      _(evaluate('[1, "2"] instance of tNumbers')).must_equal false
      _(evaluate('{a: "x", b: [1], c: 3} instance of tPair')).must_equal true
      _(evaluate('{a: "x", b: ["y"]} instance of tPair')).must_equal false
      _(evaluate('[{a: "x", b: []}] instance of list<tPair>')).must_equal true
    end

    it "should give null for a name neither knows" do
      _(evaluate("1 instance of tUnknown")).must_be_nil
      _(FEEL.evaluate("1 instance of tNumbers")).must_be_nil
    end

    it "should parse a type" do
      _(AST::TypeExpression.parse("list<number>").name).must_equal "list<number>"
      _(AST::TypeExpression.parse("t-name")).must_be_nil
    end

    describe :coerce do
      def coerce(text, value)
        AST::TypeExpression.parse(text).coerce(value, types)
      end

      it "should convert by DMN's implicit conversions, or give null" do
        _(coerce("number", 1)).must_equal 1
        _(coerce("number", [1])).must_equal 1
        _(coerce("tNumbers", 1)).must_equal [1]
        _(coerce("number", [1, 2])).must_be_nil
        _(coerce("number", "1")).must_be_nil
        _(coerce("date and time", Date.new(2000, 1, 2))).must_equal DateAndTime.new(Date.new(2000, 1, 2), TimeOfDay.new(0, 0, 0, 0))
        _(coerce("tUnknown", "anything")).must_equal "anything"
        _(coerce("number", nil)).must_be_nil
      end
    end
  end
end
