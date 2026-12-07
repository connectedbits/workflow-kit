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
            category: "C",
          },
        }
        result = decision_table.evaluate(variables)
        _(result).must_equal({ "message" => "Message 1" })
      end

      # DMN 1.5 section 8.2.11: only a single rule can match.
      it "should be null when more than one rule matches" do
        definitions = Definitions.from_xml(fixture_source("test_unique.dmn"))
        decision_table = definitions.decisions.first.decision_table
        _(decision_table.evaluate(input: { category: "B" })).must_be_nil
      end
    end

    describe "hit policies" do
      # A table on `n` with rules `>= 1` -> "a", `>= 2` -> "c", `>= 3` -> "b",
      # whose output values rank "a", "b", "c".
      def table(hit_policy, aggregation: nil, outputs: '<output name="out"><outputValues><text>"a", "b", "c"</text></outputValues></output>',
        entries: ['"a"', '"c"', '"b"'])
        rules = entries.each_with_index.map do |entry, index|
          outputs_xml = Array(entry).map { |text| "<outputEntry><text>#{text}</text></outputEntry>" }.join
          "<rule><inputEntry><text>&gt;= #{index + 1}</text></inputEntry>#{outputs_xml}</rule>"
        end.join
        xml = <<~XML
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
            <decision id="t" name="t">
              <decisionTable hitPolicy="#{hit_policy}" #{"aggregation=\"#{aggregation}\"" if aggregation}>
                <input><inputExpression><text>n</text></inputExpression></input>
                #{outputs}
                #{rules}
              </decisionTable>
            </decision>
          </definitions>
        XML
        Definitions.from_xml(xml).decisions.first.decision_table
      end

      it "should raise for an output cell that isn't FEEL, naming its rule" do
        error = _ { table("FIRST", entries: ['"a', '"c"', '"b"']).evaluate(n: 1) }.must_raise FEEL::SyntaxError
        _(error.message).must_match(/\ARule nil, output 1: /)
      end

      it "should leave out an empty output cell" do
        outputs = '<output name="a"/><output name="b"/>'
        _(table("FIRST", outputs: outputs, entries: [["1", ""]]).evaluate(n: 1)).must_equal({ "a" => 1 })
      end

      it "should raise for an output whose dotted name nests in another's value" do
        outputs = '<output name="price"/><output name="price.amount"/>'
        error = _ { table("FIRST", outputs: outputs, entries: [%w[1 2]]).evaluate(n: 1) }.must_raise EvaluationError
        _(error.message).must_include 'Output "price.amount" of rule nil nests in "price"'
      end

      describe "evaluating only what its policy needs" do
        # The outputs evaluated, in order: each rule's output calls `seen`.
        def seen(hit_policy, n, entries: ['seen("a")', 'seen("c")', 'seen("b")'])
          log = []
          result = table(hit_policy, entries: entries).evaluate(n: n, seen: ->(value) { log << value && value })
          [result, log]
        end

        it "should evaluate the first match's outputs alone with FIRST" do
          _(seen("FIRST", 3)).must_equal [{ "out" => "a" }, ["a"]]
        end

        it "should stop at a second match with UNIQUE, a violation, evaluating no outputs" do
          _(seen("UNIQUE", 3)).must_equal [nil, []]
          _(seen("UNIQUE", 1)).must_equal [{ "out" => "a" }, ["a"]]
        end

        it "should stop at the first output that differs with ANY" do
          _(seen("ANY", 3)).must_equal [nil, %w[a c]]
          _(seen("ANY", 3, entries: ['seen("a")', 'seen("a")', 'seen("a")'])).must_equal [{ "out" => "a" }, %w[a a a]]
        end

        it "should evaluate every match's outputs where it ranks or gathers them" do
          _(seen("PRIORITY", 3)).must_equal [{ "out" => "a" }, %w[a c b]]
          _(seen("COLLECT", 2)).must_equal [[{ "out" => "a" }, { "out" => "c" }], %w[a c]]
        end

        it "should stop testing a rule at its first input entry that isn't true" do
          log = []
          xml = <<~XML
            <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
              <decision id="t" name="t">
                <decisionTable hitPolicy="COLLECT">
                  <input><inputExpression><text>a</text></inputExpression></input>
                  <input><inputExpression><text>b</text></inputExpression></input>
                  <output name="out"/>
                  <rule><inputEntry><text>1</text></inputEntry><inputEntry><text>seen(1)</text></inputEntry><outputEntry><text>"one"</text></outputEntry></rule>
                  <rule><inputEntry><text>2</text></inputEntry><inputEntry><text>seen(2)</text></inputEntry><outputEntry><text>"two"</text></outputEntry></rule>
                </decisionTable>
              </decision>
            </definitions>
          XML
          table = Definitions.from_xml(xml).decisions.first.decision_table
          _(table.evaluate(a: 2, b: 2, seen: ->(value) { log << value && value })).must_equal [{ "out" => "two" }]
          _(log).must_equal [2]
        end
      end

      it "should take the first match by rule order with FIRST" do
        _(table("FIRST").evaluate(n: 3)).must_equal({ "out" => "a" })
      end

      it "should take the match with the highest priority output with PRIORITY" do
        _(table("PRIORITY").evaluate(n: 2)).must_equal({ "out" => "a" })
        _(table("PRIORITY", entries: ['"c"', '"b"', '"c"']).evaluate(n: 3)).must_equal({ "out" => "b" })
      end

      it "should take a match only when all agree with ANY" do
        _(table("ANY", entries: ['"a"', '"a"', '"b"']).evaluate(n: 2)).must_equal({ "out" => "a" })
        _(table("ANY").evaluate(n: 2)).must_be_nil
      end

      it "should compare ANY's matches as FEEL does" do
        times = ['date and time("2026-01-01T10:00:00Z")', 'date and time("2026-01-01T11:00:00+01:00")']
        _(table("ANY", outputs: '<output name="out"/>', entries: times).evaluate(n: 2)["out"].to_s).must_equal "2026-01-01T10:00:00Z"
        _(table("ANY", outputs: '<output name="out"/>', entries: %w[1 1.0]).evaluate(n: 2)).must_equal({ "out" => 1 })
      end

      it "should list the matches in rule order or by priority" do
        _(table("RULE ORDER").evaluate(n: 3)).must_equal([{ "out" => "a" }, { "out" => "c" }, { "out" => "b" }])
        _(table("OUTPUT ORDER").evaluate(n: 3)).must_equal([{ "out" => "a" }, { "out" => "b" }, { "out" => "c" }])
        _(table("COLLECT").evaluate(n: 2)).must_equal([{ "out" => "a" }, { "out" => "c" }])
      end

      it "should aggregate the matches with COLLECT" do
        numbers = { outputs: '<output name="out"/>', entries: %w[10 20 30] }
        _(table("COLLECT", aggregation: "SUM", **numbers).evaluate(n: 3)).must_equal({ "out" => 60 })
        _(table("COLLECT", aggregation: "COUNT", **numbers).evaluate(n: 2)).must_equal({ "out" => 2 })
        _(table("COLLECT", aggregation: "MIN", **numbers).evaluate(n: 3)).must_equal({ "out" => 10 })
        _(table("COLLECT", aggregation: "MAX", **numbers).evaluate(n: 3)).must_equal({ "out" => 30 })
        _(table("COLLECT", aggregation: "SUM", **numbers).evaluate(n: 0)).must_be_nil
      end

      it "should count a match with an empty output cell, whichever rule it is" do
        [["", "5"], ["5", ""]].each do |entries|
          _(table("COLLECT", aggregation: "COUNT", outputs: '<output name="out"/>', entries: entries).evaluate(n: 2)).must_equal({ "out" => 2 })
        end
      end

      it "should rank compound outputs left to right" do
        outputs = '<output name="x"><outputValues><text>"a", "b"</text></outputValues></output>' \
                  '<output name="y"><outputValues><text>1, 2</text></outputValues></output>'
        result = table("OUTPUT ORDER", outputs: outputs, entries: [['"b"', "1"], ['"a"', "2"], ['"a"', "1"]]).evaluate(n: 3)
        _(result).must_equal([{ "x" => "a", "y" => 1 }, { "x" => "a", "y" => 2 }, { "x" => "b", "y" => 1 }])
      end

      it "should give the default output entries when no rule matches" do
        outputs = '<output name="out"><defaultOutputEntry><text>"none"</text></defaultOutputEntry></output>'
        _(table("UNIQUE", outputs: outputs).evaluate(n: 0)).must_equal({ "out" => "none" })
      end

      it "should keep the hit policy and aggregation in JSON" do
        json = table("COLLECT", aggregation: "SUM").as_json
        _(json[:hit_policy]).must_equal :collect
        _(json[:aggregation]).must_equal :sum
        _(DecisionTable.from_json(json).evaluate(n: 0)).must_be_nil
        _(DecisionTable.from_json(table("PRIORITY").as_json).evaluate(n: 2)).must_equal({ "out" => "a" })
      end

      it "should reject an unknown hit policy" do
        _ { table("SOMETIMES") }.must_raise ArgumentError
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
        _(definitions.evaluate("approval", variables: { age: 21 })).must_equal("Approved")
        _(definitions.evaluate("approval", variables: { age: 12 })).must_equal("Declined")
      end

      it "should let a decision use the value of a required decision with an unnamed output" do
        _(definitions.evaluate("message", variables: { age: 21 })).must_equal("Application Approved")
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
  describe "output entries" do
    it "should read a name in scope whole" do
      definitions = Definitions.from_xml(<<~XML)
        <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="http://example.com/d">
          <decision id="t" name="t">
            <decisionTable>
              <input><inputExpression typeRef="number"><text>x</text></inputExpression></input>
              <output name="o" />
              <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>decision A 2.1 + 1</text></outputEntry></rule>
            </decisionTable>
          </decision>
        </definitions>
      XML
      _(definitions.evaluate("t", variables: { "x" => 1, "decision A 2.1" => 1 })).must_equal(2)
    end
  end
end
