# frozen_string_literal: true

require "test_helper"

module DMN
  describe Decision do
    describe :evaluate do
      it "should evaluate literal expressions" do
        definitions = Definitions.from_xml(fixture_source("test_literal_decision.dmn"))
        decision = definitions.decisions.first
        variables = {
          age: 16,
        }
        result = decision.evaluate(variables)
        _(result).must_equal({ "age_classification" => "minor" })
      end

      it "should raise for a blank literal expression instead of returning nil" do
        decision = Decision.new(
          id: "blank", name: "Blank", decision_table: nil, variable: nil,
          literal_expression: FEEL::LiteralExpression.new(text: ""), information_requirements: nil,
        )
        _(-> { decision.evaluate({}) }).must_raise FEEL::SyntaxError
      end
    end

    it "should evaluate decision tables" do
      definitions = Definitions.from_xml(fixture_source("test.dmn"))
      decision = definitions.decisions.last
      variables = {
        input: {
          category:       "E",
          reference_date: Date.new(2018, 01, 04),
        },
      }
      result = decision.evaluate(variables)
      _(result["period_begin"]).must_be_kind_of(Date)
      _(result["period_begin"]).must_equal(Date.new(2018, 01, 04))
      _(result["period_duration"]).must_equal(FEEL::Duration.parse("P3M"))
      _(result["period_duration"].to_months).must_equal(3)
    end
  end
end
