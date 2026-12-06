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

  describe "output mapping" do
    let(:execution) { BPMN.new(fixture_source("io_mapping.bpmn")).start(variables: { order_id: "order-123", total_price: 25.0, customer: { name: "John", iban: "DE456" } }) }

    it "should see the task's own result" do
      execution.child_by_step_id("CollectMoney").signal({ payment_status: "OK" })
      _(execution.variables["status"]).must_equal "OK"
    end
  end
end
