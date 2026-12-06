# frozen_string_literal: true

require "test_helper"

module BPMN
  # Messages published with a time to live wait for a catcher, as in Zeebe,
  # and reach at most one instance of each process.
  describe "buffered messages" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Order" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToPaid</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToPaid" sourceRef="Start" targetRef="Paid" />
            <bpmn:receiveTask id="Paid" messageRef="Message_Paid"><bpmn:incoming>ToPaid</bpmn:incoming></bpmn:receiveTask>
          </bpmn:process>
          <bpmn:process id="Audit" isExecutable="true">
            <bpmn:startEvent id="AuditStart"><bpmn:outgoing>ToSeen</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToSeen" sourceRef="AuditStart" targetRef="Seen" />
            <bpmn:intermediateCatchEvent id="Seen">
              <bpmn:incoming>ToSeen</bpmn:incoming>
              <bpmn:messageEventDefinition messageRef="Message_Paid" />
            </bpmn:intermediateCatchEvent>
          </bpmn:process>
          <bpmn:message id="Message_Paid" name="Order Paid">
            <bpmn:extensionElements><zeebe:subscription correlationKey="=order_id" /></bpmn:extensionElements>
          </bpmn:message>
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }

    def order(context = self.context, id = 7)
      context.start(process_id: "Order", variables: { order_id: id })
    end

    def paid?(execution)
      execution.child_by_step_id("Paid").completed?
    end

    it "should give a message to a catcher that starts waiting before it expires" do
      _(context.throw_message("Order Paid", correlation_key: 7, ttl: 1.hour, variables: { amount: 30 })).must_equal []
      execution = order
      _(paid?(execution)).must_equal true
      _(execution.variables["amount"]).must_equal 30
    end

    it "should drop it once it expires" do
      context.throw_message("Order Paid", correlation_key: 7, ttl: "PT1H")
      execution = travel_to(2.hours.from_now) { order }
      _(paid?(execution)).must_equal false
      _(context.message_buffer.messages).must_be_empty
    end

    it "should keep nothing without a time to live" do
      context.throw_message("Order Paid", correlation_key: 7)
      _(paid?(order)).must_equal false
    end

    it "should match the correlation key" do
      context.throw_message("Order Paid", correlation_key: 8, ttl: 1.hour)
      _(paid?(order)).must_equal false
      _(paid?(order(context, 8))).must_equal true
    end

    it "should reach one instance of a process, and each other process" do
      first = order
      second = order
      _(context.throw_message("Order Paid", correlation_key: 7, ttl: 1.hour)).must_equal [first]
      _(paid?(second)).must_equal false
      _(paid?(order)).must_equal false
      audit = context.start(process_id: "Audit", variables: { order_id: 7 })
      _(audit.child_by_step_id("Seen")).must_be :completed?
    end

    it "should reject a message whose id is still buffered" do
      context.throw_message("Order Paid", correlation_key: 7, ttl: 1.hour, message_id: "pay-1")
      _(context.throw_message("Order Paid", correlation_key: 7, ttl: 1.hour, message_id: "pay-1")).must_equal []
      _(context.message_buffer.messages.size).must_equal 1
      context.throw_message("Order Paid", correlation_key: 7, ttl: 1.hour, message_id: "pay-2")
      _(context.message_buffer.messages.size).must_equal 2
    end

    it "should buffer nothing with no time to live left" do
      context.throw_message("Order Paid", correlation_key: 7, ttl: 0)
      context.throw_message("Order Paid", correlation_key: 7, ttl: "PT0S")
      _(context.message_buffer.messages).must_be_empty
    end

    it "should keep the buffer through serialization" do
      context.throw_message("Order Paid", correlation_key: 7, ttl: 1.hour, variables: { amount: 30 })
      restored = BPMN.new(sources).restore_state(context.serialize_state)
      execution = order(restored)
      _(paid?(execution)).must_equal true
      _(execution.variables["amount"]).must_equal 30
      _(restored.message_buffer.messages.first.process_ids).must_equal ["Order"]
    end
  end
end
