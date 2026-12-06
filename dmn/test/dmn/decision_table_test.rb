# frozen_string_literal: true

require "test_helper"

module DMN
  describe DecisionTable do
    describe :evaluate do
      it "should evaluate decision with unique hit policy" do
        definitions = Definitions.from_xml(fixture_source("test_unique.dmn"))
        decision_table = definitions.decisions.first.decision_table
        variables = {
          input: {
            category: "B",
          },
        }
        result = decision_table.evaluate(variables)
        _(result).must_equal({ "message" => "Message 2" })
      end
    end

    it "should evaluate rule order hit policy" do
      definitions = Definitions.from_xml(fixture_source("test_rule_order.dmn"))
      decision_table = definitions.decisions.first.decision_table
      variables = {
        input: {
          category: "A",
        },
      }
      result = decision_table.evaluate(variables)
      _(result).must_equal([
        { "message" => "Message 1" },
        { "message" => "Message 3" },
        { "message" => "Message 4" },
        { "message" => "Message 5" },
      ])
    end

    describe "unnamed output" do
      let(:definitions) { Definitions.from_xml(fixture_source("test_unnamed_output.dmn")) }

      it "should name a single unnamed output after the decision" do
        _(definitions.evaluate("approval", variables: { age: 21 })).must_equal({ "Approval" => "Approved" })
        _(definitions.evaluate("approval", variables: { age: 12 })).must_equal({ "Approval" => "Declined" })
      end

      it "should let a decision use the value of a required decision with an unnamed output" do
        _(definitions.evaluate("message", variables: { age: 21 })).must_equal({ "Message" => "Application Approved" })
      end

      it "should raise when a table with several outputs leaves one unnamed" do
        error = _ { definitions.evaluate("two_unnamed_outputs") }.must_raise(EvaluationError)
        _(error.message).must_include("Output 1 of rule \"only_rule\" has no name")
      end
    end

    it "should raise when an input is missing an input expression" do
      definitions = Definitions.from_xml(fixture_source("test_empty_input_expression.dmn"))
      decision_table = definitions.decisions.first.decision_table
      error = assert_raises(SyntaxError) do
        decision_table.evaluate({})
      end
      _(error.message).must_match(/missing an input expression but it is required/)
    end

    it "should evaluate a decision table with no inputs" do
      definitions = Definitions.from_xml(fixture_source("test_no_inputs.dmn"))
      decision_table = definitions.decisions.first.decision_table
      result = decision_table.evaluate({})
      _(result).must_equal({ "result" => "Always" })
    end

    it "should evaluate a decision with no matching rules" do
      definitions = Definitions.from_xml(fixture_source("test_no_matching_rules.dmn"))
      decision_table = definitions.decisions.first.decision_table
      variables = {
        input: {
          input_1: 1,
          input_2: 2,
        },
      }
      result = decision_table.evaluate(variables)
      _(result).must_be_nil
    end

    describe "? input placeholder" do
      it "should match contains(?, ...) in input entries" do
        definitions = Definitions.from_xml(fixture_source("test_input_placeholder.dmn"))
        decision_table = definitions.decisions.first.decision_table
        result = decision_table.evaluate(description: "This is urgent", priority: 1)
        _(result).must_equal({ "action" => "Escalate" })
      end

      it "should match ? > n in input entries" do
        definitions = Definitions.from_xml(fixture_source("test_input_placeholder.dmn"))
        decision_table = definitions.decisions.first.decision_table
        result = decision_table.evaluate(description: "Normal request", priority: 8)
        _(result).must_equal({ "action" => "Review" })
      end

      it "should match starts with(?, ...) in input entries" do
        definitions = Definitions.from_xml(fixture_source("test_input_placeholder.dmn"))
        decision_table = definitions.decisions.first.decision_table
        result = decision_table.evaluate(description: "Bug in login flow", priority: 2)
        _(result).must_equal({ "action" => "Triage" })
      end

      it "should match ? in both input entries of the same rule" do
        definitions = Definitions.from_xml(fixture_source("test_input_placeholder.dmn"))
        decision_table = definitions.decisions.first.decision_table
        result = decision_table.evaluate(description: "A critical issue", priority: 4)
        _(result).must_equal({ "action" => "Prioritize" })
      end

      it "should not match when only one ? input entry matches" do
        definitions = Definitions.from_xml(fixture_source("test_input_placeholder.dmn"))
        decision_table = definitions.decisions.first.decision_table
        result = decision_table.evaluate(description: "A critical issue", priority: 2)
        _(result).must_equal({ "action" => "Queue" })
      end

      it "should fall through to default when no placeholder matches" do
        definitions = Definitions.from_xml(fixture_source("test_input_placeholder.dmn"))
        decision_table = definitions.decisions.first.decision_table
        result = decision_table.evaluate(description: "Normal request", priority: 3)
        _(result).must_equal({ "action" => "Queue" })
      end
    end
  end
end
