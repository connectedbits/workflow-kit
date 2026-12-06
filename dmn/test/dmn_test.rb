# frozen_string_literal: true

require "test_helper"
require "active_support/core_ext/object/deep_dup"

module DMN

  describe :module do
    it "should have a version number" do
      _(DMN::VERSION).wont_be_nil
    end
  end

  describe :decide do
    it "should evaluate a decision" do
      variables = {
        violation: {
          type:         "speed",
          actual_speed: 100,
          speed_limit:  65,
        },
      }
      _(DMN.decide("fine_decision", definitions_xml: fixture_source("fine.dmn"), variables: variables)).must_equal({ "amount" => 1000, "points" => 7 })
    end

    # DMN 1.5 section 8.1: "A single output has no name, only a value." And as
    # Zeebe gives a decision's result.
    it "should give a decision's value: a single output bare, several as a context" do
      xml = <<~XML
        <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="d">
          <decision id="literal" name="literal">
            <variable name="age_classification" />
            <literalExpression><text>if age >= 18 then "adult" else "minor"</text></literalExpression>
          </decision>
          <decision id="first" name="first">
            <decisionTable hitPolicy="FIRST">
              <input><inputExpression><text>age</text></inputExpression></input>
              <output name="band" />
              <rule><inputEntry><text>&lt; 18</text></inputEntry><outputEntry><text>"young"</text></outputEntry></rule>
              <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>"grown"</text></outputEntry></rule>
            </decisionTable>
          </decision>
          <decision id="collect" name="collect">
            <decisionTable hitPolicy="COLLECT">
              <input><inputExpression><text>age</text></inputExpression></input>
              <output name="tag" />
              <rule><inputEntry><text>&gt; 10</text></inputEntry><outputEntry><text>"a"</text></outputEntry></rule>
              <rule><inputEntry><text>&gt; 20</text></inputEntry><outputEntry><text>"b"</text></outputEntry></rule>
            </decisionTable>
          </decision>
          <decision id="both" name="both">
            <decisionTable>
              <input><inputExpression><text>age</text></inputExpression></input>
              <output name="band" /><output name="adult" />
              <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>"any"</text></outputEntry><outputEntry><text>age >= 18</text></outputEntry></rule>
            </decisionTable>
          </decision>
        </definitions>
      XML
      decide = ->(id) { DMN.decide(id, definitions_xml: xml, variables: { age: 30 }) }
      _(decide.("literal")).must_equal "adult"
      _(decide.("first")).must_equal "grown"
      _(decide.("collect")).must_equal %w[a b]
      _(decide.("both")).must_equal({ "band" => "any", "adult" => true })
    end

    it "should evaluate a decision from parsed definitions" do
      definitions = DMN.definitions_from_xml(fixture_source("test_literal_decision.dmn"))
      decision_id = definitions.decisions.first.id
      _(DMN.decide(decision_id, definitions: definitions)).must_equal definitions.evaluate(decision_id)
    end
  end

  describe :evaluate do
    it "should evaluate a FEEL expression with variables" do
      _(DMN.evaluate("a + 1", variables: { a: 1 })).must_equal 2
    end

    it "should raise a syntax error for an invalid expression" do
      _ { DMN.evaluate("1 +") }.must_raise DMN::SyntaxError
    end
  end

  describe :test do
    it "should test an input against unary tests" do
      _(DMN.test(5, "> 3")).must_equal true
      _(DMN.test(1, "> limit", variables: { limit: 3 })).must_equal false
      _(DMN.test(3, "< limit in force", variables: { "limit in force" => 5 })).must_equal true
    end

    it "should raise a syntax error for invalid unary tests" do
      _ { DMN.test(1, ">>") }.must_raise DMN::SyntaxError
    end
  end

  describe :as_json do
    # Decisions have either a decision table or a literal expression, and the
    # variable is optional, so as_json can't assume any of them.
    it "should serialize every fixture" do
      Dir[File.join(GEM_ROOT, "test/fixtures/files/*.dmn")].each do |path|
        definitions = DMN.definitions_from_xml(File.read(path))
        json = definitions.as_json
        _(json[:decisions].length).must_equal definitions.decisions.length, path
      end
    end

    describe "round trip" do
      # as_json output as is (symbol keys), after real JSON (string keys),
      # and as a JSON string.
      def round_trips(definitions)
        json = definitions.as_json
        { "as_json" => json, "JSON" => JSON.parse(JSON.generate(json)), "a JSON string" => JSON.generate(json) }
      end

      it "should read back what as_json writes, for every fixture" do
        paths = Dir[File.join(GEM_ROOT, "test/fixtures/files/*.dmn")]
        _(paths).wont_be_empty
        paths.each do |path|
          definitions = DMN.definitions_from_xml(File.read(path))
          round_trips(definitions).each do |how, json|
            restored = DMN.definitions_from_json(json)
            _(restored.as_json).must_equal definitions.as_json, "#{File.basename(path)} via #{how}"
          end
        end
      end

      # Decisions with inputs used elsewhere in the tests. A nil decision id
      # means the fixture's first decision.
      [
        ["fine.dmn", "fine_decision", { violation: { type: "speed", actual_speed: 100, speed_limit: 65 } }],
        ["test.dmn", "primary_decision", { input: { category: "E", reference_date: Date.new(2018, 1, 4), test_date: Date.new(2018, 1, 3) } }],
        ["test_literal_decision.dmn", nil, { age: 16 }],
        ["test_unique.dmn", nil, { input: { category: "B" } }],
        ["test_rule_order.dmn", nil, { input: { category: "A" } }],
        ["test_no_inputs.dmn", nil, {}],
        ["test_no_matching_rules.dmn", nil, { input: { input_1: 1, input_2: 2 } }],
        ["test_input_placeholder.dmn", nil, { description: "A critical issue", priority: 4 }],
      ].each do |fixture, decision_id, variables|
        it "should decide #{fixture} the same as from XML" do
          xml = fixture_source(fixture)
          definitions = DMN.definitions_from_xml(xml)
          decision_id ||= definitions.decisions.first.id
          # evaluate merges required decisions' results into variables, so
          # each call gets its own copy.
          expected = DMN.decide(decision_id, definitions_xml: xml, variables: variables.deep_dup)

          round_trips(definitions).each do |how, json|
            result = DMN.decide(decision_id, definitions_json: json, variables: variables.deep_dup)
            message = "#{fixture} via #{how}"
            expected.nil? ? _(result).must_be_nil(message) : _(result).must_equal(expected, message)
          end
        end
      end

      it "should read each element's JSON with string keys" do
        definitions = DMN.definitions_from_xml(fixture_source("test.dmn"))
        decision = definitions.decisions.find(&:decision_table)
        table = decision.decision_table
        [
          [Decision, decision],
          [DecisionTable, table],
          [Rule, table.rules.first],
          [Input, table.inputs.first],
          [Output, table.outputs.first],
          [InformationRequirement, definitions.decisions.flat_map { |d| d.information_requirements.to_a }.first],
          [FEEL::LiteralExpression, table.inputs.first.input_expression],
          [FEEL::UnaryTests, table.rules.first.input_entries.first],
        ].each do |type, element|
          _(element).wont_be_nil type.name
          json = element.as_json
          _(type.from_json(JSON.parse(JSON.generate(json))).as_json).must_equal json, type.name
        end
      end

      it "should unwrap XmlParser's whole output" do
        hash = XmlParser.parse(fixture_source("fine.dmn"), ordered: Definitions::ORDERED_ELEMENTS)
        _(hash.keys).must_equal [:definitions]
        _(DMN.definitions_from_json(hash).decisions.size).must_equal 1
      end

      it "should raise for definitions that aren't a hash or JSON" do
        _ { DMN.definitions_from_json([]) }.must_raise ArgumentError
        _ { DMN.definitions_from_json("not json") }.must_raise JSON::ParserError
      end

      it "should keep an input that has no input expression" do
        json = Input.from_json({ id: "input_1", label: "Input" }).as_json
        _(json[:input_expression]).must_be_nil
        _(Input.from_json(json).as_json).must_equal json
      end

      it "should keep an empty input expression, which raises when evaluated" do
        definitions = DMN.definitions_from_xml(fixture_source("test_empty_input_expression.dmn"))
        round_trips(definitions).each_value do |json|
          decision_table = DMN.definitions_from_json(json).decisions.first.decision_table
          _ { decision_table.evaluate({}) }.must_raise DMN::SyntaxError
        end
      end
    end

    it "should leave out the parts a decision doesn't have" do
      decision = DMN.definitions_from_xml(fixture_source("fine.dmn")).decisions.first.as_json
      _(decision[:decision_table]).wont_be_nil
      _(decision[:literal_expression]).must_be_nil
    end
  end

  describe :config do
    it "should warn that DMN.config is deprecated" do
      _ { _(DMN.config).must_be_kind_of DMN::Configuration }.must_output nil, /DMN.config and DMN.configure are deprecated/
    end

    it "should warn that DMN.configure is deprecated and still yield the config" do
      yielded = nil
      _ { DMN.configure { |config| yielded = config } }.must_output nil, /deprecated.*use FEEL.config instead/
      _(yielded).must_be_kind_of DMN::Configuration
    end
  end
end
