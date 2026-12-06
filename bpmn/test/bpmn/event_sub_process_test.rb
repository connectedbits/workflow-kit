# frozen_string_literal: true

require "test_helper"

module BPMN
  # Event subprocesses: armed while the scope around them is active, started
  # by their start event's trigger. An interrupting one ends the rest of
  # the scope; a non-interrupting one runs alongside and stays armed.
  describe "event subprocesses" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Order" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToWork</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToWork" sourceRef="Start" targetRef="Work" />
            <bpmn:userTask id="Work"><bpmn:incoming>ToWork</bpmn:incoming><bpmn:outgoing>ToSub</bpmn:outgoing></bpmn:userTask>
            <bpmn:sequenceFlow id="ToSub" sourceRef="Work" targetRef="Sub" />
            <bpmn:subProcess id="Sub">
              <bpmn:incoming>ToSub</bpmn:incoming>
              <bpmn:outgoing>ToEnd</bpmn:outgoing>
              <bpmn:startEvent id="SubStart"><bpmn:outgoing>ToFail</bpmn:outgoing></bpmn:startEvent>
              <bpmn:sequenceFlow id="ToFail" sourceRef="SubStart" targetRef="Fail" />
              <bpmn:endEvent id="Fail">
                <bpmn:incoming>ToFail</bpmn:incoming>
                <bpmn:errorEventDefinition id="FailError" errorRef="Error_Failed" />
              </bpmn:endEvent>
              <bpmn:subProcess id="OnFailure" triggeredByEvent="true">
                <bpmn:startEvent id="FailureStart">
                  <bpmn:outgoing>ToHandle</bpmn:outgoing>
                  <bpmn:errorEventDefinition id="FailureError" errorRef="Error_Failed" />
                </bpmn:startEvent>
                <bpmn:sequenceFlow id="ToHandle" sourceRef="FailureStart" targetRef="Handle" />
                <bpmn:userTask id="Handle"><bpmn:incoming>ToHandle</bpmn:incoming></bpmn:userTask>
              </bpmn:subProcess>
            </bpmn:subProcess>
            <bpmn:sequenceFlow id="ToEnd" sourceRef="Sub" targetRef="End" />
            <bpmn:endEvent id="End"><bpmn:incoming>ToEnd</bpmn:incoming></bpmn:endEvent>
            <bpmn:subProcess id="OnCancel" triggeredByEvent="true">
              <bpmn:startEvent id="CancelStart">
                <bpmn:outgoing>ToRefund</bpmn:outgoing>
                <bpmn:messageEventDefinition id="CancelMessage" messageRef="Message_Cancel" />
              </bpmn:startEvent>
              <bpmn:sequenceFlow id="ToRefund" sourceRef="CancelStart" targetRef="Refund" />
              <bpmn:userTask id="Refund"><bpmn:incoming>ToRefund</bpmn:incoming></bpmn:userTask>
            </bpmn:subProcess>
            <bpmn:subProcess id="OnPing" triggeredByEvent="true">
              <bpmn:startEvent id="PingStart" isInterrupting="false">
                <bpmn:outgoing>ToLog</bpmn:outgoing>
                <bpmn:messageEventDefinition id="PingMessage" messageRef="Message_Ping" />
              </bpmn:startEvent>
              <bpmn:sequenceFlow id="ToLog" sourceRef="PingStart" targetRef="Log" />
              <bpmn:userTask id="Log"><bpmn:incoming>ToLog</bpmn:incoming></bpmn:userTask>
            </bpmn:subProcess>
            <bpmn:subProcess id="OnLate" triggeredByEvent="true">
              <bpmn:startEvent id="LateStart" isInterrupting="false">
                <bpmn:outgoing>ToRemind</bpmn:outgoing>
                <bpmn:timerEventDefinition id="LateTimer"><bpmn:timeDuration>PT1H</bpmn:timeDuration></bpmn:timerEventDefinition>
              </bpmn:startEvent>
              <bpmn:sequenceFlow id="ToRemind" sourceRef="LateStart" targetRef="Remind" />
              <bpmn:userTask id="Remind"><bpmn:incoming>ToRemind</bpmn:incoming></bpmn:userTask>
            </bpmn:subProcess>
          </bpmn:process>
          <bpmn:error id="Error_Failed" name="Failed" errorCode="failed" />
          <bpmn:message id="Message_Cancel" name="Cancel" />
          <bpmn:message id="Message_Ping" name="Ping" />
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }
    let(:execution) { context.start }

    def tasks(execution)
      execution.waiting_tasks.map { |task| task.step.id }
    end

    it "should arm the event subprocesses while their scope is active" do
      _(execution.children.select(&:waiting?).map { |child| child.step.id }).must_equal %w[CancelStart PingStart LateStart Work]
      _(tasks(execution)).must_equal %w[Work]
    end

    describe "interrupting" do
      before { execution.throw_message("Cancel", variables: { reason: "changed mind" }) }

      it "should end the rest of the scope and run the event subprocess" do
        _(execution.child_by_step_id("Work")).must_be :terminated?
        _(execution.child_by_step_id("PingStart")).must_be :terminated?
        _(tasks(execution)).must_equal %w[Refund]
        _(execution.variables["reason"]).must_equal "changed mind"
      end

      it "should complete the scope when it completes" do
        execution.waiting_tasks.first.signal
        _(execution).must_be :completed?
      end
    end

    describe "non-interrupting" do
      before { 2.times { execution.throw_message("Ping") } }

      it "should run alongside, once per trigger, staying armed" do
        _(tasks(execution).sort).must_equal %w[Log Log Work]
        _(execution.children_by_step_id("PingStart").count(&:waiting?)).must_equal 1
      end

      it "should keep the scope going until it completes" do
        execution.child_by_step_id("Work").signal
        execution.child_by_step_id("Sub").waiting_tasks.first.signal
        _(execution).wont_be :completed?
        execution.waiting_tasks.each(&:signal)
        _(execution).must_be :completed?
      end
    end

    it "should fire a timer once" do
      execution
      travel 2.hours
      execution.check_expired_timers
      execution.check_expired_timers
      _(tasks(execution).sort).must_equal %w[Remind Work]
      _(execution.children_by_step_id("LateStart").count(&:waiting?)).must_equal 0
    end

    it "should catch an error thrown in its scope, inside a subprocess" do
      execution.child_by_step_id("Work").signal
      sub = execution.child_by_step_id("Sub")
      _(tasks(sub)).must_equal %w[Handle]
      sub.waiting_tasks.first.signal
      _(sub).must_be :completed?
      _(execution.child_by_step_id("End")).must_be :completed?
    end

    it "should arm the event subprocesses of a called process" do
      xml = sources.sub("</bpmn:definitions>", <<~XML + "</bpmn:definitions>")
        <bpmn:process id="Caller" isExecutable="true">
          <bpmn:startEvent id="CallerStart"><bpmn:outgoing>ToCall</bpmn:outgoing></bpmn:startEvent>
          <bpmn:sequenceFlow id="ToCall" sourceRef="CallerStart" targetRef="Call" />
          <bpmn:callActivity id="Call" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0">
            <bpmn:extensionElements><zeebe:calledElement processId="Order" /></bpmn:extensionElements>
            <bpmn:incoming>ToCall</bpmn:incoming>
          </bpmn:callActivity>
        </bpmn:process>
      XML
      caller = BPMN.new(xml).start(process_id: "Caller")
      caller.throw_message("Cancel")
      _(tasks(caller)).must_equal %w[Refund]
    end

    it "should stay armed through serialization" do
      restored = BPMN.new(sources).restore(execution.serialize)
      restored.throw_message("Cancel")
      _(tasks(restored)).must_equal %w[Refund]
    end
  end
end
