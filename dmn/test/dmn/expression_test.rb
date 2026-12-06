# frozen_string_literal: true

require "test_helper"

module DMN
  describe Expression do
    # Definitions holding the given elements.
    def definitions(body)
      Definitions.from_xml(<<~XML)
        <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="n">
          #{body}
        </definitions>
      XML
    end

    def literal(text)
      "<literalExpression><text>#{text}</text></literalExpression>"
    end

    # The value of a decision `x` whose logic is the given expression.
    def value(expression, variables = {}, extra = "")
      definitions(%(<decision id="x" name="x"><variable name="x"/>#{expression}</decision>#{extra}))
        .evaluate("x", variables: variables)["x"]
    end

    it "should evaluate a context's entries in order, each seeing those before it" do
      context = <<~XML
        <context>
          <contextEntry><variable name="a"/>#{literal("n + 1")}</contextEntry>
          <contextEntry><variable name="b"/>#{literal("a * 2")}</contextEntry>
        </context>
      XML
      _(value(context, n: 1)).must_equal({ "a" => 2, "b" => 4 })
    end

    it "should give a context's unnamed entry as its result" do
      context = <<~XML
        <context>
          <contextEntry><variable name="a"/>#{literal("2")}</contextEntry>
          <contextEntry>#{literal("a + 1")}</contextEntry>
        </context>
      XML
      _(value(context)).must_equal(3)
    end

    it "should keep a list's items in order, whatever their kind" do
      list = "<list>#{literal("1")}<context><contextEntry><variable name=\"a\"/>#{literal("2")}</contextEntry></context>#{literal("3")}</list>"
      _(value(list)).must_equal([1, { "a" => 2 }, 3])
    end

    it "should give a relation as a list of contexts" do
      relation = <<~XML
        <relation>
          <column name="name"/><column name="age"/>
          <row>#{literal('"Ann"')}#{literal("30")}</row>
          <row>#{literal('"Bob"')}#{literal("n")}</row>
        </relation>
      XML
      _(value(relation, n: 40)).must_equal([{ "name" => "Ann", "age" => 30 }, { "name" => "Bob", "age" => 40 }])
    end

    it "should evaluate a conditional, null for a condition that isn't a boolean" do
      conditional = ->(test) { "<conditional><if>#{literal(test)}</if><then>#{literal('"yes"')}</then><else>#{literal('"no"')}</else></conditional>" }
      _(value(conditional.call("2 > 1"))).must_equal("yes")
      _(value(conditional.call("null"))).must_equal("no")
      _(value(conditional.call('"abc"'))).must_be_nil
    end

    it "should filter a list, null for a match that isn't a boolean" do
      filter = ->(match) { "<filter><in>#{literal("[{a: 1}, {a: 2}, {a: 3}]")}</in><match>#{literal(match)}</match></filter>" }
      _(value(filter.call("a >= 2"))).must_equal([{ "a" => 2 }, { "a" => 3 }])
      _(value(filter.call("item.a = 1"))).must_equal([{ "a" => 1 }])
      _(value(filter.call('if a = 1 then true else "no"'))).must_be_nil
    end

    it "should iterate with for, some and every" do
      iterator = ->(kind, body) { %(<#{kind} iteratorVariable="x"><in>#{literal("[1, 2, 3]")}</in>#{body}</#{kind}>) }
      _(value(iterator.call("for", "<return>#{literal("x * 2")}</return>"))).must_equal([2, 4, 6])
      _(value(iterator.call("some", "<satisfies>#{literal("x > 2")}</satisfies>"))).must_equal(true)
      _(value(iterator.call("every", "<satisfies>#{literal("x > 2")}</satisfies>"))).must_equal(false)
      _(value(iterator.call("some", "<satisfies>#{literal('if x = 3 then true else "no"')}</satisfies>"))).must_be_nil
    end

    describe "business knowledge models" do
      let(:bkm) do
        <<~XML
          <businessKnowledgeModel id="b" name="fee">
            <variable name="fee"/>
            <encapsulatedLogic>
              <formalParameter name="amount"/>
              <formalParameter name="rate"/>
              #{literal("amount * rate")}
            </encapsulatedLogic>
          </businessKnowledgeModel>
        XML
      end

      it "should be callable by name from FEEL" do
        _(value(literal("fee(200, 0.1)"), {}, bkm)).must_equal(20)
        _(value(literal("fee(rate: 0.5, amount: 10)"), {}, bkm)).must_equal(5)
      end

      it "should be callable by a boxed invocation, an unbound parameter being null" do
        invocation = ->(bindings) do
          "<invocation>#{literal("fee")}#{bindings.map { |name, text| %(<binding><parameter name="#{name}"/>#{literal(text)}</binding>) }.join}</invocation>"
        end
        _(value(invocation.call("amount" => "n", "rate" => "0.25"), { n: 8 }, bkm)).must_equal(2)
        _(value(invocation.call("amount" => "n"), { n: 8 }, bkm)).must_be_nil
        _(value(invocation.call("amount" => "1", "rate" => "1", "other" => "1"), {}, bkm)).must_be_nil
      end

      it "should evaluate a decision table as its body, its single output as its value" do
        table_bkm = <<~XML
          <businessKnowledgeModel id="b" name="grade">
            <variable name="grade"/>
            <encapsulatedLogic>
              <formalParameter name="score"/>
              <decisionTable>
                <input><inputExpression><text>score</text></inputExpression></input>
                <output name="g"/>
                <rule><inputEntry><text>&gt;= 50</text></inputEntry><outputEntry><text>"pass"</text></outputEntry></rule>
                <rule><inputEntry><text>&lt; 50</text></inputEntry><outputEntry><text>"fail"</text></outputEntry></rule>
              </decisionTable>
            </encapsulatedLogic>
          </businessKnowledgeModel>
        XML
        _(value(literal("grade(70)"), {}, table_bkm)).must_equal("pass")
      end
    end

    describe "decision services" do
      let(:model) do
        definitions(<<~XML)
          <inputData id="i" name="n"/>
          <decision id="double" name="double">
            <variable name="double"/>
            <informationRequirement><requiredInput href="#i"/></informationRequirement>
            #{literal("n * 2")}
          </decision>
          <decision id="triple" name="triple">
            <variable name="triple"/>
            <informationRequirement><requiredInput href="#i"/></informationRequirement>
            #{literal("n * 3")}
          </decision>
          <decisionService id="one" name="one">
            <outputDecision href="#double"/>
            <inputData href="#i"/>
          </decisionService>
          <decisionService id="both" name="both">
            <outputDecision href="#double"/>
            <outputDecision href="#triple"/>
            <inputData href="#i"/>
          </decisionService>
          <decision id="x" name="x">
            <variable name="x"/>
            #{literal("one(5) + both(n: 1).triple")}
          </decision>
        XML
      end

      it "should give a single output decision's value, or a context of several" do
        _(model.evaluate("one", variables: { n: 4 })).must_equal({ "one" => 8 })
        _(model.evaluate("both", variables: { n: 4 })).must_equal({ "both" => { "double" => 8, "triple" => 12 } })
      end

      it "should be callable from FEEL as a function of its inputs" do
        _(model.evaluate("x")["x"]).must_equal(13)
      end
    end

    describe "types" do
      let(:item_definitions) do
        <<~XML
          <itemDefinition name="tNumbers" isCollection="true"><typeRef>number</typeRef></itemDefinition>
          <itemDefinition name="t-person">
            <itemComponent name="name"><typeRef>string</typeRef></itemComponent>
            <itemComponent name="ages"><typeRef>tNumbers</typeRef></itemComponent>
          </itemDefinition>
          <itemDefinition name="tReturnsNumber"><functionItem outputTypeRef="number"/></itemDefinition>
        XML
      end

      # The value of a decision `x` whose variable's type is `type_ref`.
      def typed(type_ref, text, extra = "")
        definitions(%(<decision id="x" name="x"><variable name="x" typeRef="#{type_ref}"/>#{literal(text)}</decision>#{item_definitions}#{extra}))
          .evaluate("x")["x"]
      end

      it "should convert a decision's value to its variable's type, or null" do
        _(typed("tNumbers", "1")).must_equal [1]
        _(typed("number", "[1]")).must_equal 1
        _(typed("string", "1")).must_be_nil
        _(typed("t-person", '{name: "Ann", ages: 3, other: true}')).must_be_nil
        _(typed("t-person", '{name: "Ann", ages: [3], other: true}')).must_equal({ "name" => "Ann", "ages" => [3], "other" => true })
        _(typed("date and time", "date(2000, 1, 2)")).must_equal DateTime.new(2000, 1, 2)
      end

      it "should test against item definitions with instance of" do
        _(typed("boolean", "[1, 2] instance of tNumbers")).must_equal true
        _(typed("boolean", '[1, "2"] instance of tNumbers')).must_equal false
      end

      it "should convert a typed expression's value" do
        xml = %(<decision id="x" name="x"><variable name="x"/><literalExpression typeRef="tNumbers"><text>1</text></literalExpression></decision>)
        _(definitions(xml + item_definitions).evaluate("x")["x"]).must_equal [1]
      end

      it "should not call a business knowledge model with an argument it can't convert" do
        bkm = <<~XML
          <businessKnowledgeModel id="b" name="half">
            <variable name="half" typeRef="tReturnsNumber"/>
            <encapsulatedLogic>
              <formalParameter name="n" typeRef="number"/>
              #{literal('if n = 0 then "zero" else n / 2')}
            </encapsulatedLogic>
          </businessKnowledgeModel>
        XML
        _(typed("Any", "half([4])", bkm)).must_equal 2
        _(typed("Any", 'half("4")', bkm)).must_be_nil
        _(typed("Any", "half(0)", bkm)).must_be_nil
      end

      it "should not call a decision service with an argument it can't convert" do
        service = <<~XML
          <inputData id="i" name="n"><variable name="n" typeRef="number"/></inputData>
          <decision id="d" name="d"><variable name="d"/>#{literal("if n = null then \"called\" else n")}</decision>
          <decisionService id="s" name="s"><outputDecision href="#d"/><inputData href="#i"/></decisionService>
        XML
        _(typed("Any", "s([5])", service)).must_equal 5
        _(typed("Any", 's("5")', service)).must_be_nil
      end

      it "should call a business knowledge model by name" do
        bkm = <<~XML
          <businessKnowledgeModel id="b" name="double">
            <encapsulatedLogic><formalParameter name="n"/>#{literal("n * 2")}</encapsulatedLogic>
          </businessKnowledgeModel>
        XML
        _(definitions(bkm).evaluate("double", variables: { n: 3 })).must_equal({ "double" => 6 })
      end
    end

    it "should be three-valued in some and every" do
      some = ->(test) { %(<some iteratorVariable="i"><in>#{literal("l")}</in><satisfies>#{literal(test)}</satisfies></some>) }
      every = ->(test) { %(<every iteratorVariable="i"><in>#{literal("l")}</in><satisfies>#{literal(test)}</satisfies></every>) }
      _(value(some.("i > 2"), l: [1, 3])).must_equal true
      _(value(some.("i > 5"), l: [1, 3])).must_equal false
      _(value(some.("i > n"), l: [1, 3])).must_be_nil # i > null is null
      _(value(some.("i"), l: [1, 3])).must_be_nil     # not a boolean
      _(value(every.("i > 0"), l: [1, 3])).must_equal true
      _(value(every.("i > 2"), l: [1, 3])).must_equal false
      _(value(every.("i > n"), l: [1, 3])).must_be_nil
      _(value(every.("i > 0"), l: nil)).must_be_nil
    end

    it "should bind a boxed invocation of a built-in by its parameter names" do
      invocation = %(<invocation>#{literal("substring")}<binding><parameter name="string"/>#{literal('"hello"')}</binding><binding><parameter name="start position"/>#{literal("2")}</binding></invocation>)
      _(value(invocation)).must_equal "ello"
      wrong = %(<invocation>#{literal("substring")}<binding><parameter name="text"/>#{literal('"hello"')}</binding></invocation>)
      _(value(wrong)).must_be_nil
    end

    it "should round trip each boxed kind through as_json" do
      xml = <<~XML
        <decision id="x" name="x">
          <variable name="x"/>
          <context>
            <contextEntry><variable name="r"/><relation><column name="a"/><row>#{literal("n")}</row><row>#{literal("2")}</row></relation></contextEntry>
            <contextEntry><variable name="c"/><conditional><if>#{literal("n > 1")}</if><then>#{literal('"big"')}</then><else>#{literal('"small"')}</else></conditional></contextEntry>
            <contextEntry><variable name="f"/><filter><in>#{literal("r")}</in><match>#{literal("item.a > 1")}</match></filter></contextEntry>
            <contextEntry><variable name="s"/><some iteratorVariable="i"><in>#{literal("r")}</in><satisfies>#{literal("i.a = 2")}</satisfies></some></contextEntry>
            <contextEntry><variable name="e"/><every iteratorVariable="i"><in>#{literal("r")}</in><satisfies>#{literal("i.a > 0")}</satisfies></every></contextEntry>
            <contextEntry><variable name="u"/><invocation>#{literal("upper case")}<binding><parameter name="string"/>#{literal("c")}</binding></invocation></contextEntry>
          </context>
        </decision>
      XML
      original = definitions(xml)
      copy = Definitions.from_json(original.as_json)
      _(copy.as_json).must_equal(original.as_json)
      expected = { "r" => [{ "a" => 5 }, { "a" => 2 }], "c" => "big", "f" => [{ "a" => 5 }, { "a" => 2 }], "s" => true, "e" => true, "u" => "BIG" }
      _(copy.evaluate("x", variables: { n: 5 })).must_equal({ "x" => expected })
    end

    it "should round trip through as_json" do
      xml = <<~XML
        <decision id="x" name="x">
          <variable name="x"/>
          <context>
            <contextEntry><variable name="l" typeRef="tNumbers"/><list typeRef="tNumbers">#{literal("1")}#{literal("n")}</list></contextEntry>
            <contextEntry><variable name="f"/><functionDefinition><formalParameter name="v"/>#{literal("v + 1")}</functionDefinition></contextEntry>
            <contextEntry>
              <for iteratorVariable="i"><in>#{literal("l")}</in><return>#{literal("f(i)")}</return></for>
            </contextEntry>
          </context>
        </decision>
        <itemDefinition name="tNumbers" isCollection="true"><typeRef>number</typeRef></itemDefinition>
      XML
      original = definitions(xml)
      copy = Definitions.from_json(original.as_json)
      _(copy.as_json).must_equal(original.as_json)
      _(copy.evaluate("x", variables: { n: 5 })).must_equal({ "x" => [2, 6] })
    end
  end
end
