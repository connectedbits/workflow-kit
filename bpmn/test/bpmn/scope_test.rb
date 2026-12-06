# frozen_string_literal: true

require "test_helper"

module BPMN
  # What an expression sees: the variables of every scope from the process
  # down to the activity, nearer ones winning.
  describe "variable scope" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Scope" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToSub</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToSub" sourceRef="Start" targetRef="Sub" />
            <bpmn:subProcess id="Sub">
              <bpmn:incoming>ToSub</bpmn:incoming>
              <bpmn:outgoing>ToEnd</bpmn:outgoing>
              <bpmn:startEvent id="SubStart"><bpmn:outgoing>ToGateway</bpmn:outgoing></bpmn:startEvent>
              <bpmn:sequenceFlow id="ToGateway" sourceRef="SubStart" targetRef="Gateway" />
              <bpmn:exclusiveGateway id="Gateway" default="ToSmall">
                <bpmn:incoming>ToGateway</bpmn:incoming>
                <bpmn:outgoing>ToBig</bpmn:outgoing>
                <bpmn:outgoing>ToSmall</bpmn:outgoing>
              </bpmn:exclusiveGateway>
              <bpmn:sequenceFlow id="ToBig" sourceRef="Gateway" targetRef="Big">
                <bpmn:conditionExpression>=x &gt; 1</bpmn:conditionExpression>
              </bpmn:sequenceFlow>
              <bpmn:sequenceFlow id="ToSmall" sourceRef="Gateway" targetRef="Small" />
              <bpmn:scriptTask id="Big">
                <bpmn:extensionElements>
                  <zeebe:ioMapping><zeebe:input source="=x + 1" target="y" /></zeebe:ioMapping>
                  <zeebe:script expression="=x * y" resultVariable="product" />
                </bpmn:extensionElements>
                <bpmn:incoming>ToBig</bpmn:incoming>
                <bpmn:outgoing>BigToSubEnd</bpmn:outgoing>
              </bpmn:scriptTask>
              <bpmn:sequenceFlow id="BigToSubEnd" sourceRef="Big" targetRef="SubEnd" />
              <bpmn:task id="Small"><bpmn:incoming>ToSmall</bpmn:incoming><bpmn:outgoing>SmallToSubEnd</bpmn:outgoing></bpmn:task>
              <bpmn:sequenceFlow id="SmallToSubEnd" sourceRef="Small" targetRef="SubEnd" />
              <bpmn:endEvent id="SubEnd"><bpmn:incoming>BigToSubEnd</bpmn:incoming><bpmn:incoming>SmallToSubEnd</bpmn:incoming></bpmn:endEvent>
            </bpmn:subProcess>
            <bpmn:sequenceFlow id="ToEnd" sourceRef="Sub" targetRef="End" />
            <bpmn:endEvent id="End"><bpmn:incoming>ToEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
        </bpmn:definitions>
      XML
    end
    let(:execution) { BPMN.new(sources).start(variables: { x: 5 }) }
    let(:sub) { execution.child_by_step_id("Sub") }

    it "should let a gateway inside a subprocess see the process's variables" do
      _(sub.child_by_step_id("Big")).wont_be_nil
      _(sub.child_by_step_id("Small")).must_be_nil
    end

    it "should let an input mapping and a script inside a subprocess see them" do
      big = sub.child_by_step_id("Big")
      _(big.variables["y"]).must_equal 6
      big.run
      _(execution.variables["product"]).must_equal 30
      _(execution).must_be :completed?
    end
  end

  # As in Zeebe: input mappings make variables local to the activity, and an
  # activity with output mappings passes on only those.
  describe "io mappings" do
    let(:execution) { BPMN.new(fixture_source("io_mapping.bpmn")).start(variables: { order_id: "order-123", total_price: 25.0, customer: { name: "John", iban: "DE456" } }) }

    before { execution.child_by_step_id("CollectMoney").signal({ payment_status: "OK" }) }

    it "should let an output mapping see the task's own result" do
      _(execution.variables["status"]).must_equal "OK"
    end

    it "should keep the inputs and the result local" do
      _(execution.variables.keys).must_equal %w[order_id total_price customer status]
    end
  end

  describe "a terminated activity" do
    # As in Zeebe, output mappings apply when an activity completes, not
    # when it is terminated.
    it "should not apply its output mappings" do
      execution = BPMN.new(fixture_source("io_mapping.bpmn")).start(variables: { order_id: "order-123", total_price: 25.0, customer: { name: "John", iban: "DE456" }, status: "pending" })
      execution.child_by_step_id("CollectMoney").terminate
      _(execution.variables["status"]).must_equal "pending"
    end
  end

  describe "call activity" do
    def call_sources(called_element, mappings = "")
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Caller" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToCall</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToCall" sourceRef="Start" targetRef="Call" />
            <bpmn:callActivity id="Call">
              <bpmn:extensionElements>#{called_element}#{mappings}</bpmn:extensionElements>
              <bpmn:incoming>ToCall</bpmn:incoming>
              <bpmn:outgoing>ToEnd</bpmn:outgoing>
            </bpmn:callActivity>
            <bpmn:sequenceFlow id="ToEnd" sourceRef="Call" targetRef="End" />
            <bpmn:endEvent id="End"><bpmn:incoming>ToEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
          <bpmn:process id="Callee" isExecutable="true">
            <bpmn:startEvent id="CalleeStart"><bpmn:outgoing>ToDouble</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToDouble" sourceRef="CalleeStart" targetRef="Double" />
            <bpmn:scriptTask id="Double">
              <bpmn:extensionElements><zeebe:script expression="=x * 2" resultVariable="doubled" /></bpmn:extensionElements>
              <bpmn:incoming>ToDouble</bpmn:incoming>
              <bpmn:outgoing>ToCalleeEnd</bpmn:outgoing>
            </bpmn:scriptTask>
            <bpmn:sequenceFlow id="ToCalleeEnd" sourceRef="Double" targetRef="CalleeEnd" />
            <bpmn:endEvent id="CalleeEnd"><bpmn:incoming>ToCalleeEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
        </bpmn:definitions>
      XML
    end

    def call_callee(called_element, mappings = "")
      execution = BPMN.new(call_sources(called_element, mappings)).start(process_id: "Caller", variables: { x: 5 })
      execution.child_by_step_id("Call").child_by_step_id("Double").run
      execution
    end

    it "should pass the caller's variables in and the called process's back by default" do
      execution = call_callee(%(<zeebe:calledElement processId="Callee" />))
      _(execution).must_be :completed?
      _(execution.variables["doubled"]).must_equal 10
    end

    it "should pass in only the input mappings without propagateAllParentVariables" do
      execution = call_callee(%(<zeebe:calledElement processId="Callee" propagateAllParentVariables="false" />), %(<zeebe:ioMapping><zeebe:input source="=x + 1" target="x" /></zeebe:ioMapping>))
      _(execution.variables["doubled"]).must_equal 12
      _(execution.variables["x"]).must_equal 5
    end

    it "should pass back only the output mappings without propagateAllChildVariables" do
      execution = call_callee(%(<zeebe:calledElement processId="Callee" propagateAllChildVariables="false" />), %(<zeebe:ioMapping><zeebe:output source="=doubled + 1" target="result" /></zeebe:ioMapping>))
      _(execution.variables["result"]).must_equal 11
      _(execution.variables).wont_include "doubled"
    end

    it "should pass back nothing without propagateAllChildVariables or output mappings" do
      execution = call_callee(%(<zeebe:calledElement processId="Callee" propagateAllChildVariables="false" />))
      _(execution).must_be :completed?
      _(execution.variables.keys).must_equal %w[x]
    end
  end
end
