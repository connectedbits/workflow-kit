# frozen_string_literal: true

require "test_helper"

module BPMN
  # As in Zeebe: a message's subscription names a correlation key, evaluated
  # when a catcher starts waiting, and a message reaches only the catchers
  # waiting with its name and key.
  describe "message correlation" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Orders" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToPaid</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToPaid" sourceRef="Start" targetRef="Paid" />
            <bpmn:intermediateCatchEvent id="Paid">
              <bpmn:incoming>ToPaid</bpmn:incoming>
              <bpmn:outgoing>ToEnd</bpmn:outgoing>
              <bpmn:messageEventDefinition id="PaidMessage" messageRef="Message_Paid" />
            </bpmn:intermediateCatchEvent>
            <bpmn:sequenceFlow id="ToEnd" sourceRef="Paid" targetRef="End" />
            <bpmn:endEvent id="End"><bpmn:incoming>ToEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
          <bpmn:message id="Message_Paid" name="Order Paid">
            <bpmn:extensionElements><zeebe:subscription correlationKey="=order_id" /></bpmn:extensionElements>
          </bpmn:message>
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }

    before do
      @a = context.start(variables: { order_id: "a" })
      @b = context.start(variables: { order_id: 5 })
    end
    let(:a) { @a }
    let(:b) { @b }

    it "should evaluate the key when the catcher starts waiting" do
      _(a.child_by_step_id("Paid").correlation_key).must_equal "a"
      _(b.child_by_step_id("Paid").correlation_key).must_equal "5"
    end

    it "should reach only the instance waiting with that key" do
      _(context.throw_message("Order Paid", correlation_key: "5", variables: { amount: 3 })).must_equal [b]
      _(b).must_be :completed?
      _(b.variables["amount"]).must_equal 3
      _(a.child_by_step_id("Paid")).must_be :waiting?
    end

    it "should reach no catcher with another key, or none" do
      _(context.throw_message("Order Paid", correlation_key: "c")).must_be_empty
      _(context.throw_message("Order Paid")).must_be_empty
      _(a.child_by_step_id("Paid")).must_be :waiting?
    end

    it "should match keys within an execution too" do
      a.throw_message("Order Paid", correlation_key: "b")
      _(a.child_by_step_id("Paid")).must_be :waiting?
      a.throw_message("Order Paid", correlation_key: "a")
      _(a).must_be :completed?
    end

    it "should keep the key through serialization" do
      restored = BPMN.new(sources).tap { |c| c.restore(a.serialize) }
      _(restored.throw_message("Order Paid", correlation_key: "a").first).must_be :completed?
    end

    it "should list an execution once in its context" do
      _(context.executions).must_equal [a, b]
    end
  end
end
