# frozen_string_literal: true

require "test_helper"

module BPMN
  # What a model must be to load, and what it says when it isn't: as a
  # model from the web, a modeler or a user would be.
  describe "loading" do
    def model(body, executable: true, messages: "")
      <<~XML
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
          #{messages}
          <bpmn:process id="P" isExecutable="#{executable}">
            #{body}
          </bpmn:process>
        </bpmn:definitions>
      XML
    end

    let(:gateway) { fixture_source("exclusive_gateway_test.bpmn") }

    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Loading" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToService</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToService" sourceRef="Start" targetRef="Service" />
            <bpmn:serviceTask id="Service"><bpmn:incoming>ToService</bpmn:incoming></bpmn:serviceTask>
            <bpmn:adHocSubProcess id="AdHoc" />
          </bpmn:process>
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }

    it "should refuse XML that isn't well-formed, rather than load what it read" do
      cut = sources[0, sources.index("<bpmn:serviceTask")]
      error = _ { BPMN.new(cut) }.must_raise InvalidDefinitions
      _(error.message).must_match(/\AInvalid XML at line \d+, column \d+: /)
    end

    it "should load an ad-hoc subprocess" do
      _(context.process_by_id("Loading").element_by_id("AdHoc")).must_be_kind_of AdHocSubProcess
    end

    it "should leave a service task with no task type waiting when run" do
      service = context.start.child_by_step_id("Service")
      service.run
      _(service).must_be :waiting?
    end

    it "should read boolean attributes one way" do
      _(BPMN.boolean("true", default: false)).must_equal true
      _(BPMN.boolean(" 1 ", default: false)).must_equal true
      _(BPMN.boolean("false", default: true)).must_equal false
      _(BPMN.boolean(false, default: true)).must_equal false
      _(BPMN.boolean(nil, default: true)).must_equal true
      _(BPMN.boolean("maybe", default: false)).must_equal false
      _(Process.new(id: "P", is_executable: true)).must_be :executable?
    end

    it "should know DMN by its namespace, with no diagram" do
      dmn = <<~XML
        <definitions xmlns="https://www.omg.org/spec/DMN/20191111/MODEL/" id="d" name="d" namespace="d">
          <decision id="greet" name="greet"><literalExpression><text>"hi"</text></literalExpression></decision>
        </definitions>
      XML
      context = BPMN.new([dmn, gateway])
      _(context.decisions.map(&:id)).must_equal ["greet"]
      _(context.processes.map(&:id)).must_equal ["ExclusiveGatewayTest"]
    end

    it "should leave the ids of other vendors' extension elements alone" do
      xml = model('<bpmn:task id="T"><bpmn:extensionElements><v:target xmlns:v="urn:vendor" id="P" /></bpmn:extensionElements></bpmn:task>')
      _(BPMN.new(xml).processes.first.id).must_equal "P"
    end

    it "should refuse what isn't XML, or isn't BPMN" do
      _(_ { BPMN.new("not a model") }.must_raise(InvalidDefinitions).message).must_match(/\AInvalid XML at line 1, /)
      _ { BPMN.new("<html><body/></html>") }.must_raise InvalidDefinitions
    end

    it "should wire flows from their sourceRef and targetRef alone" do
      bare = gateway.gsub(%r{\s*<bpmn:(incoming|outgoing)>[^<]*</bpmn:\1>}, "")
      execution = BPMN.new(bare).start(variables: { action: "ok" })
      _(execution.child_by_step_id("EndOK").completed?).must_equal true
      _(execution.step.element_by_id("ExclusiveGateway").outgoing.map(&:id).sort).must_equal %w[FlowDefault FlowNotOK FlowOK]
    end

    it "should pass over Zeebe attributes it doesn't know" do
      xml = model(<<~XML)
        <bpmn:userTask id="Form">
          <bpmn:extensionElements>
            <zeebe:formDefinition formId="invoice-form" bindingType="deployment" />
            <zeebe:taskDefinition type="review" retries="3" somethingNew="yes" />
          </bpmn:extensionElements>
        </bpmn:userTask>
      XML
      task = BPMN.new(xml).processes.first.element_by_id("Form")
      _(task.extension_elements.form_definition.form_id).must_equal "invoice-form"
    end

    describe "a reference to nothing" do
      {
        "a flow's target"     => ['<bpmn:startEvent id="S" /><bpmn:sequenceFlow id="F" sourceRef="S" targetRef="Gone" />',
                                  'SequenceFlow F: its target (targetRef) "Gone"'],
        "a step's flow"       => ['<bpmn:startEvent id="S"><bpmn:outgoing>Gone</bpmn:outgoing></bpmn:startEvent>',
                                  'StartEvent S: its outgoing flow "Gone"'],
        "a default flow"      => ['<bpmn:exclusiveGateway id="G" default="Gone" />', 'ExclusiveGateway G: its default flow "Gone"'],
        "a boundary's host"   => ['<bpmn:boundaryEvent id="B" attachedToRef="Gone"><bpmn:timerEventDefinition /></bpmn:boundaryEvent>',
                                  'BoundaryEvent B: its host (attachedToRef) "Gone"'],
        "a message"           => ['<bpmn:intermediateCatchEvent id="C"><bpmn:messageEventDefinition messageRef="Gone" /></bpmn:intermediateCatchEvent>',
                                  'IntermediateCatchEvent C: its message "Gone" isn\'t defined'],
        "a receive's message" => ['<bpmn:receiveTask id="R" messageRef="Gone" />', 'ReceiveTask R: its message "Gone" isn\'t defined'],
      }.each do |what, (body, message)|
        it "should refuse #{what}, naming it" do
          error = _ { BPMN.new(model(body)) }.must_raise InvalidDefinitions
          _(error.message).must_include message
        end
      end
    end

    describe "what the engine can't run" do
      [
        ['<bpmn:complexGateway id="X" />', "a complex gateway (X)"],
        ['<bpmn:transaction id="X" />', "a transaction (X)"],
        ['<bpmn:task id="X"><bpmn:standardLoopCharacteristics /></bpmn:task>', "a standard loop"],
        ['<bpmn:subProcess id="Sub"><bpmn:intermediateThrowEvent id="X"><bpmn:linkEventDefinition name="L" /></bpmn:intermediateThrowEvent></bpmn:subProcess>', "a link event"],
      ].each do |body, what|
        it "should refuse #{what} in an executable process, and load it in one that isn't" do
          error = _ { BPMN.new(model(body)) }.must_raise InvalidDefinitions
          _(error.message).must_equal "Process P has #{what}, which the engine can't run."
          _(BPMN.new(model(body, executable: false)).processes.size).must_equal 1
        end
      end

      it "should refuse a condition that isn't FEEL, as Camunda 7's, in an executable process" do
        xml = gateway.sub('=action = "ok"', "${action == 'ok'}")
        error = _ { BPMN.new(xml) }.must_raise InvalidDefinitions
        _(error.message).must_include "SequenceFlow FlowOK: its condition \"${action == 'ok'}\" isn't a FEEL expression"
        _(error.message).must_include "Camunda 7"
        _(BPMN.new(xml.sub('isExecutable="true"', 'isExecutable="false"')).processes.size).must_equal 1
      end
    end

    describe "a gateway no flow out of which can be taken" do
      let(:no_default) { gateway.sub(' default="FlowDefault"', "").sub('targetRef="EndDefault" />', 'targetRef="EndDefault"><bpmn:conditionExpression>=false</bpmn:conditionExpression></bpmn:sequenceFlow>') }

      it "should raise an incident and wait, then go on when signalled with new variables" do
        execution = BPMN.new(no_default).start(variables: { action: "maybe" })
        gateway_step = execution.child_by_step_id("ExclusiveGateway")
        _(gateway_step.waiting?).must_equal true
        _(execution.incidents.first&.incident).must_equal({
          "message"    => "ExclusiveGateway ExclusiveGateway: no outgoing flow's condition is true, and it has no default flow.",
          "element_id" => "ExclusiveGateway",
        })

        gateway_step.signal(action: "ok")
        _(execution.completed?).must_equal true
        _(execution.child_by_step_id("EndOK").completed?).must_equal true
        _(execution.incidents).must_be_empty
      end

    end

    describe "a FEEL expression that doesn't parse" do
      it "should run a condition with space before its =, as loading checked it" do
        xml = gateway.sub('=action = "ok"', "\n          =action = \"ok\"\n        ")
        execution = BPMN.new(xml).start(variables: { action: "ok" })
        _(execution.child_by_step_id("EndOK")).wont_be_nil
      end

      it "should be refused at load, naming where it is, rather than once a step reaches it" do
        error = _ { BPMN.new(gateway.sub('=action = "ok"', '=action = = "ok"')) }.must_raise InvalidDefinitions
        _(error.message).must_match(/\ASequenceFlow FlowOK: its condition expression "=action = = \\"ok\\"" isn't valid FEEL \(.*line 1, column \d+/)
      end

      [
        ['<bpmn:serviceTask id="X"><bpmn:extensionElements><zeebe:taskDefinition type="t" /><zeebe:ioMapping><zeebe:input source="=a +" target="b" /></zeebe:ioMapping></bpmn:extensionElements></bpmn:serviceTask>', "ServiceTask X: its source"],
        ['<bpmn:userTask id="X"><bpmn:extensionElements><zeebe:taskSchedule dueDate="=now( + 1" /></bpmn:extensionElements></bpmn:userTask>', "UserTask X: its due date"],
        ['<bpmn:intermediateCatchEvent id="X"><bpmn:timerEventDefinition id="TimerEventDefinition_1"><bpmn:timeDuration>=duration(</bpmn:timeDuration></bpmn:timerEventDefinition></bpmn:intermediateCatchEvent>', "IntermediateCatchEvent X: its time duration"],
        ['<bpmn:scriptTask id="X"><bpmn:extensionElements><zeebe:script expression="=" resultVariable="r" /></bpmn:extensionElements></bpmn:scriptTask>', "ScriptTask X: its expression"],
      ].each do |body, where|
        it "should be refused wherever it is: #{where}" do
          error = _ { BPMN.new(model(body)) }.must_raise InvalidDefinitions
          _(error.message).must_include "#{where} "
          _(BPMN.new(model(body, executable: false)).processes.size).must_equal 1
        end
      end

      it "should be refused in a message's correlation key" do
        messages = '<bpmn:message id="M" name="Paid"><bpmn:extensionElements><zeebe:subscription correlationKey="=order id =" /></bpmn:extensionElements></bpmn:message>'
        error = _ { BPMN.new(model('<bpmn:startEvent id="S" />', messages: messages)) }.must_raise InvalidDefinitions
        _(error.message).must_include "Message M: its correlation key"
      end

      it "should leave what Zeebe doesn't read as FEEL alone: headers, properties, labels and documentation" do
        body = <<~XML
          <bpmn:serviceTask id="X" name="=Total">
            <bpmn:documentation>=== notes ===</bpmn:documentation>
            <bpmn:extensionElements>
              <zeebe:taskDefinition type="t" />
              <zeebe:taskHeaders><zeebe:header key="k" value="=not ( FEEL" /></zeebe:taskHeaders>
              <zeebe:properties><zeebe:property name="p" value="=(" /></zeebe:properties>
            </bpmn:extensionElements>
          </bpmn:serviceTask>
        XML
        _(BPMN.new(model(body)).processes.size).must_equal 1
      end
    end

    it "should refuse to restore a state at a step the processes don't have" do
      state = JSON.parse(BPMN.new(fixture_source("timer_event_definition_test.bpmn")).start.serialize)
      state["children"].last["step_id"] = "Renamed"
      error = _ { BPMN.restore(fixture_source("timer_event_definition_test.bpmn"), execution_state: state) }.must_raise ExecutionError
      _(error.message).must_include '"Renamed"'
    end

    describe "lint" do
      it "should warn of what loads but won't run as meant" do
        body = <<~XML
          <bpmn:serviceTask id="NoType" />
          <bpmn:scriptTask id="Inline" scriptFormat="groovy"><bpmn:script>x = 1</bpmn:script></bpmn:scriptTask>
          <bpmn:businessRuleTask id="Rule"><bpmn:extensionElements><zeebe:calledDecision decisionId="missing" resultVariable="r" /></bpmn:extensionElements></bpmn:businessRuleTask>
          <bpmn:callActivity id="Call"><bpmn:extensionElements><zeebe:calledElement processId="Elsewhere" /></bpmn:extensionElements></bpmn:callActivity>
        XML
        xml = model(body.sub('<bpmn:serviceTask id="NoType" />', '<bpmn:serviceTask id="NoType" camunda:asyncBefore="true" />'), executable: false).sub("<bpmn:definitions ", '<bpmn:definitions xmlns:camunda="http://camunda.org/schema/1.0/bpmn" ')
        _(BPMN.lint(xml)).must_equal [
          "Camunda 7 extensions aren't read (camunda:asyncBefore); the engine reads Zeebe's (zeebe:...), as Camunda 8 does.",
          "Process P isn't executable (isExecutable is false): Zeebe won't deploy it.",
          "ServiceTask NoType has no zeebe:taskDefinition type: no service can run it, so it waits for a signal.",
          "ScriptTask Inline has no zeebe:script expression: it gives nil. An inline <script> isn't run.",
          'BusinessRuleTask Rule calls decision "missing", which no DMN source given has.',
          'CallActivity Call calls process "Elsewhere", which no source given has.',
        ]
      end

      it "should not take a Web Modeler export's camunda namespace for Camunda 7" do
        xml = fixture_source("hello_world.bpmn").sub("<bpmn:definitions ", '<bpmn:definitions xmlns:camunda="http://camunda.org/schema/1.0/bpmn" camunda:diagramRelationId="abc" ')
        _(BPMN.lint([xml, fixture_source("choose_greeting.dmn")])).must_be_empty
      end

      it "should have nothing to say of a model that runs" do
        _(BPMN.lint([fixture_source("hello_world.bpmn"), fixture_source("choose_greeting.dmn")])).must_be_empty
      end
    end
  end
end
