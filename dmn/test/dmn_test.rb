# frozen_string_literal: true

require "test_helper"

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
