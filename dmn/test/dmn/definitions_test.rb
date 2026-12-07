# frozen_string_literal: true

require "test_helper"

module DMN
  describe Definitions do
    describe :from_xml do
      let(:xml) { fixture_source("test.dmn") }
      let(:definitions) { Definitions.from_xml(xml) }

      it "should parse definitions" do
        _(definitions).wont_be_nil
        _(definitions.execution_platform).must_equal("Camunda Cloud")
        _(definitions.execution_platform_version).wont_be_nil
        _(definitions.exporter).must_equal("Camunda Modeler")
        _(definitions.exporter_version).wont_be_nil
        _(definitions.id).must_equal("test")
        _(definitions.name).must_equal("Test")
        _(definitions.namespace).must_equal("http://camunda.org/schema/1.0/dmn")
        _(definitions.decisions.size).must_equal(2)
      end

      it "should find a decision by name when it has no id" do
        xml = <<~XML
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
            <decision name="greeting">
              <variable name="greeting"/>
              <literalExpression><text>"hello"</text></literalExpression>
            </decision>
          </definitions>
        XML
        _(Definitions.from_xml(xml).evaluate("greeting")).must_equal("hello")
      end

      it "should keep an expression's line breaks, so a // comment ends at one" do
        xml = <<~XML
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
            <decision id="sum" name="sum">
              <variable name="sum"/>
              <literalExpression>
                <text>1 + // one more
                  1 + date and
                  time("2018-12-08T00:00:00").day</text>
              </literalExpression>
            </decision>
          </definitions>
        XML
        definitions = Definitions.from_xml(xml)
        _(definitions.decisions.first.literal_expression.text).must_include("\n")
        _(definitions.evaluate("sum")).must_equal(10)
      end

      it "should refuse XML that isn't well-formed, rather than load what it read" do
        xml = <<~XML
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
            <decision id="sum" name="sum"><literalExpression><text>1</text></literalExpression></decision>
          </definitions>
        XML
        cut = xml[0, xml.index("</decision>")]
        error = _ { Definitions.from_xml(cut) }.must_raise DMN::SyntaxError
        _(error.message).must_match(/\AInvalid XML at line 2, column \d+: /)
        _([error.line, error.column.positive?]).must_equal [2, true]
        _ { Definitions.from_xml(xml.sub("</decision>", "</decisoin>")) }.must_raise DMN::SyntaxError
        _(_ { Definitions.from_xml("<foo/>") }.must_raise(DMN::SyntaxError).message).must_equal "Not a DMN document: its root element is <foo>, not <definitions>."
        _(Definitions.from_xml("<definitions/>").decisions).must_equal []
      end
    end

    describe "imports" do
      # Model A: an input, a decision, a type and a function. Model B
      # imports it, named `import_name`.
      def models(import_name)
        a = Definitions.from_xml(<<~XML)
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="a" name="a" namespace="http://example.com/a">
            <itemDefinition name="tPerson"><itemComponent name="name"><typeRef>string</typeRef></itemComponent></itemDefinition>
            <inputData id="person" name="person"><variable name="person" typeRef="tPerson"/></inputData>
            <decision id="greeting" name="greeting">
              <variable name="greeting"/>
              <informationRequirement><requiredInput href="#person"/></informationRequirement>
              <literalExpression><text>"Hello, " + person.name</text></literalExpression>
            </decision>
            <businessKnowledgeModel id="shout" name="shout">
              <variable name="shout"/>
              <encapsulatedLogic><formalParameter name="s"/><literalExpression><text>upper case(s)</text></literalExpression></encapsulatedLogic>
            </businessKnowledgeModel>
          </definitions>
        XML
        prefix = import_name.empty? ? "" : "#{import_name}."
        b = Definitions.from_xml(<<~XML, imports: [a])
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="b" name="b" namespace="http://example.com/b">
            <import name="#{import_name}" namespace="http://example.com/a" importType="https://www.omg.org/spec/DMN/20191111/MODEL/"/>
            <decision id="loud" name="loud">
              <variable name="loud" typeRef="string"/>
              <informationRequirement><requiredDecision href="http://example.com/a#greeting"/></informationRequirement>
              <literalExpression><text>#{prefix}shout(#{prefix}greeting) + " " + string(#{prefix}person instance of #{prefix}tPerson)</text></literalExpression>
            </decision>
          </definitions>
        XML
        [a, b]
      end

      it "should name an imported model's elements after the import" do
        _, b = models("a")
        _(b.evaluate("loud", variables: { a: { person: { name: "Ann" } } })).must_equal("HELLO, ANN true")
      end

      it "should merge an imported model's elements when the import has no name" do
        _, b = models("")
        _(b.evaluate("loud", variables: { person: { name: "Ann" } })).must_equal("HELLO, ANN true")
      end

      it "should evaluate an imported decision whose id a local decision also has" do
        a, = models("a")
        b = Definitions.from_xml(<<~XML, imports: [a])
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="b" name="b" namespace="http://example.com/b">
            <import name="a" namespace="http://example.com/a" importType="https://www.omg.org/spec/DMN/20191111/MODEL/"/>
            <decision id="greeting" name="local greeting"><variable name="local greeting"/><literalExpression><text>"hi"</text></literalExpression></decision>
            <decision id="both" name="both">
              <variable name="both"/>
              <informationRequirement><requiredDecision href="#greeting"/></informationRequirement>
              <informationRequirement><requiredDecision href="http://example.com/a#greeting"/></informationRequirement>
              <literalExpression><text>local greeting + " / " + a.greeting</text></literalExpression>
            </decision>
          </definitions>
        XML
        _(b.evaluate("both", variables: { a: { person: { name: "Ann" } } })).must_equal("hi / Hello, Ann")
      end

      # A service whose output decision requires an imported decision takes
      # that decision's input data as a parameter, named after the import.
      describe "a decision service over an imported decision" do
        let(:service_model) do
          a, = models("a")
          Definitions.from_xml(<<~XML, imports: [a])
            <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="b" name="b" namespace="http://example.com/b">
              <import name="a" namespace="http://example.com/a" importType="https://www.omg.org/spec/DMN/20191111/MODEL/"/>
              <decision id="greet twice" name="greet twice">
                <variable name="greet twice"/>
                <informationRequirement><requiredDecision href="http://example.com/a#greeting"/></informationRequirement>
                <literalExpression><text>a.greeting + "! " + a.greeting + "!"</text></literalExpression>
              </decision>
              <decisionService id="greeter" name="greeter">
                <variable name="greeter"/>
                <outputDecision href="#greet twice"/>
                <inputData href="http://example.com/a#person"/>
              </decisionService>
              <decision id="call" name="call">
                <variable name="call"/>
                <knowledgeRequirement><requiredKnowledge href="#greeter"/></knowledgeRequirement>
                <literalExpression><text>greeter({name: "Bo"})</text></literalExpression>
              </decision>
            </definitions>
          XML
        end

        it "should pass the parameter to the imported model's input data" do
          _(service_model.evaluate("call")).must_equal("Hello, Bo! Hello, Bo!")
        end

        it "should keep the parameter through as_json" do
          a, = models("a")
          json = service_model.as_json
          _(json[:decision_services].first[:input_data_namespaces]).wont_be_empty
          copy = Definitions.from_json(json, imports: [a])
          _(copy.evaluate("call")).must_equal("Hello, Bo! Hello, Bo!")
        end

        it "should take the parameter from the import's variables when called directly" do
          result = service_model.evaluate("greeter", variables: { a: { person: { name: "Cy" } } })
          _(result).must_equal "Hello, Cy! Hello, Cy!"
        end
      end

      it "should convert a function's result to an imported function type's output" do
        a = Definitions.from_xml(<<~XML)
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="a" name="a" namespace="http://example.com/a">
            <itemDefinition name="tNumberFn"><functionItem outputTypeRef="number"/></itemDefinition>
          </definitions>
        XML
        b = Definitions.from_xml(<<~XML, imports: [a])
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="b" name="b" namespace="http://example.com/b">
            <import name="a" namespace="http://example.com/a" importType="https://www.omg.org/spec/DMN/20191111/MODEL/"/>
            <businessKnowledgeModel id="f" name="f">
              <variable name="f" typeRef="a.tNumberFn"/>
              <encapsulatedLogic><literalExpression><text>"not a number"</text></literalExpression></encapsulatedLogic>
            </businessKnowledgeModel>
            <decision id="d" name="d">
              <variable name="d"/>
              <knowledgeRequirement><requiredKnowledge href="#f"/></knowledgeRequirement>
              <literalExpression><text>f()</text></literalExpression>
            </decision>
          </definitions>
        XML
        _(b.evaluate("d")).must_be_nil
      end

      it "should leave an import unresolved until its model is given" do
        a, b = models("a")
        b = Definitions.from_json(b.as_json)
        _(b.imports.map(&:name)).must_equal ["a"]
        _(b.evaluate("loud", variables: { a: { person: { name: "Ann" } } })).must_be_nil
        _(b.import(a).evaluate("loud", variables: { a: { person: { name: "Ann" } } })).must_equal("HELLO, ANN true")
      end
    end

    describe :evaluate do
      it "should call functions given to DMN.decide for that call alone" do
        xml = <<~XML
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
            <inputData id="i_price" name="price"><variable name="price"/></inputData>
            <decision id="total" name="total">
              <variable name="total"/>
              <informationRequirement><requiredInput href="#i_price"/></informationRequirement>
              <literalExpression><text>discount(price)</text></literalExpression>
            </decision>
          </definitions>
        XML
        _(DMN.decide("total", definitions_xml: xml, variables: { price: 100 }, functions: { "discount" => ->(price) { price - 10 } })).must_equal 90
        _(DMN.decide("total", definitions_xml: xml, variables: { price: 100 })).must_be_nil
        _(DMN.evaluate("tax(10)", functions: { tax: ->(n) { n * 2 } })).must_equal 20
      end

      it "should raise a DMN::SyntaxError, which is a FEEL one, saying where" do
        error = _ { DMN.evaluate("sum([1, 2)") }.must_raise DMN::SyntaxError
        _(error).must_be_kind_of FEEL::SyntaxError
        _(error.column).must_equal 10
      end

      it "should follow hrefs that name the model's namespace" do
        definitions = Definitions.from_xml(<<~XML)
          <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="http://example.com/m">
            <decision id="a" name="a"><variable name="a"/><literalExpression><text>1</text></literalExpression></decision>
            <decision id="b" name="b">
              <variable name="b"/>
              <informationRequirement><requiredDecision href="http://example.com/m#a"/></informationRequirement>
              <literalExpression><text>a + 1</text></literalExpression>
            </decision>
          </definitions>
        XML
        _(definitions.evaluate("b")).must_equal(2)
      end

      it "should evaluate decisions with dependencies" do
        definitions = Definitions.from_xml(fixture_source("test.dmn"))
        variables = {
          input: {
            category:       "E",
            reference_date: Date.new(2018, 01, 04),
            test_date:      Date.new(2018, 01, 03),
          },
        }

        result = definitions.evaluate("primary_decision", variables: variables)
        _(result).must_equal(50)

        variables[:input][:test_date] = Date.new(2018, 04, 04)
        result = definitions.evaluate("primary_decision", variables: variables)
        _(result).must_equal(100)

        variables[:input][:test_date] = Date.new(2018, 04, 05)
        result = definitions.evaluate("primary_decision", variables: variables)
        _(result).must_equal(0)
      end

      it "should leave the caller's variables unchanged" do
        definitions = Definitions.from_xml(fixture_source("test.dmn"))
        variables = { input: { category: "E", reference_date: Date.new(2018, 01, 04), test_date: Date.new(2018, 01, 03) } }
        before = variables.deep_dup

        definitions.evaluate("primary_decision", variables: variables)

        _(variables).must_equal(before)
      end
    end
  end
end
