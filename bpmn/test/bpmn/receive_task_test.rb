# frozen_string_literal: true

require "test_helper"

module BPMN
  # Receive, send and manual tasks, as Zeebe runs them.
  describe "receive, send and manual tasks" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Order" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToPaid</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToPaid" sourceRef="Start" targetRef="Paid" />
            <bpmn:receiveTask id="Paid" messageRef="Message_Paid">
              <bpmn:incoming>ToPaid</bpmn:incoming>
              <bpmn:outgoing>ToPack</bpmn:outgoing>
            </bpmn:receiveTask>
            <bpmn:boundaryEvent id="Late" attachedToRef="Paid">
              <bpmn:outgoing>ToCancelled</bpmn:outgoing>
              <bpmn:timerEventDefinition><bpmn:timeDuration>P1D</bpmn:timeDuration></bpmn:timerEventDefinition>
            </bpmn:boundaryEvent>
            <bpmn:sequenceFlow id="ToCancelled" sourceRef="Late" targetRef="Cancelled" />
            <bpmn:endEvent id="Cancelled"><bpmn:incoming>ToCancelled</bpmn:incoming></bpmn:endEvent>
            <bpmn:sequenceFlow id="ToPack" sourceRef="Paid" targetRef="Pack" />
            <bpmn:manualTask id="Pack">
              <bpmn:incoming>ToPack</bpmn:incoming>
              <bpmn:outgoing>ToNotify</bpmn:outgoing>
            </bpmn:manualTask>
            <bpmn:sequenceFlow id="ToNotify" sourceRef="Pack" targetRef="Notify" />
            <bpmn:sendTask id="Notify">
              <bpmn:extensionElements><zeebe:taskDefinition type="notify" /></bpmn:extensionElements>
              <bpmn:incoming>ToNotify</bpmn:incoming>
              <bpmn:outgoing>ToEnd</bpmn:outgoing>
            </bpmn:sendTask>
            <bpmn:sequenceFlow id="ToEnd" sourceRef="Notify" targetRef="End" />
            <bpmn:endEvent id="End"><bpmn:incoming>ToEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
          <bpmn:message id="Message_Paid" name="Order Paid">
            <bpmn:extensionElements><zeebe:subscription correlationKey="=order_id" /></bpmn:extensionElements>
          </bpmn:message>
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }
    let(:execution) { context.start(variables: { order_id: 7 }) }
    let(:paid) { execution.child_by_step_id("Paid") }

    describe "a receive task" do
      it "should wait for its message, with the correlation key" do
        _(paid).must_be :waiting?
        _(paid.message_names).must_equal ["Order Paid"]
        _(paid.correlation_key).must_equal "7"
        _(execution.throw_message("Order Paid", correlation_key: 8)).must_be_nil
        _(paid).must_be :waiting?
      end

      it "should complete on its message, with its variables" do
        _(execution.throw_message("Order Paid", correlation_key: 7, variables: { amount: 30 })).must_equal paid
        _(paid).must_be :completed?
        _(execution.variables["amount"]).must_equal 30
      end

      it "should be reached by a message published to the context" do
        execution
        _(context.throw_message("Order Paid", correlation_key: "7")).must_equal [execution]
        _(paid).must_be :completed?
      end

      it "should take boundary events" do
        execution
        travel_to(2.days.from_now) { execution.check_expired_timers }
        _(paid).must_be :terminated?
        _(execution.child_by_step_id("Cancelled")).must_be :completed?
      end

      it "should keep waiting through serialization" do
        restored = BPMN.new(sources).restore(execution.serialize)
        restored.throw_message("Order Paid", correlation_key: 7)
        _(restored.child_by_step_id("Paid")).must_be :completed?
      end
    end

    it "should pass a manual task straight through" do
      execution.throw_message("Order Paid", correlation_key: 7)
      _(execution.child_by_step_id("Pack")).must_be :completed?
    end

    it "should run a send task as a job worker" do
      execution.throw_message("Order Paid", correlation_key: 7)
      notify = execution.child_by_step_id("Notify")
      _(notify).must_be :waiting?
      _(notify.step.task_type).must_equal "notify"
      _(execution.waiting_automated_tasks).must_equal [notify]
      notify.signal
      _(execution).must_be :completed?
    end
  end
end
