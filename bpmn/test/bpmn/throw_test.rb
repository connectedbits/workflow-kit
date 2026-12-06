# frozen_string_literal: true

require "test_helper"

module BPMN
  # Errors and escalations thrown inside a process travel outward to a
  # boundary event on the nearest activity around the thrower; a message
  # reaches a catcher waiting anywhere in the process.
  describe "thrown events" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Throws" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToSub</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToSub" sourceRef="Start" targetRef="Sub" />
            <bpmn:subProcess id="Sub">
              <bpmn:incoming>ToSub</bpmn:incoming>
              <bpmn:outgoing>ToEnd</bpmn:outgoing>
              <bpmn:startEvent id="SubStart"><bpmn:outgoing>ToGate</bpmn:outgoing></bpmn:startEvent>
              <bpmn:sequenceFlow id="ToGate" sourceRef="SubStart" targetRef="Gate" />
              <bpmn:userTask id="Gate"><bpmn:incoming>ToGate</bpmn:incoming><bpmn:outgoing>ToChoice</bpmn:outgoing></bpmn:userTask>
              <bpmn:boundaryEvent id="GateFailed" attachedToRef="Gate">
                <bpmn:outgoing>ToGateFailedEnd</bpmn:outgoing>
                <bpmn:errorEventDefinition id="AnyError" />
              </bpmn:boundaryEvent>
              <bpmn:sequenceFlow id="ToGateFailedEnd" sourceRef="GateFailed" targetRef="GateFailedEnd" />
              <bpmn:endEvent id="GateFailedEnd"><bpmn:incoming>ToGateFailedEnd</bpmn:incoming></bpmn:endEvent>
              <bpmn:sequenceFlow id="ToChoice" sourceRef="Gate" targetRef="Choice" />
              <bpmn:exclusiveGateway id="Choice">
                <bpmn:incoming>ToChoice</bpmn:incoming>
                <bpmn:outgoing>ToFail</bpmn:outgoing>
                <bpmn:outgoing>ToWarn</bpmn:outgoing>
              </bpmn:exclusiveGateway>
              <bpmn:sequenceFlow id="ToFail" sourceRef="Choice" targetRef="Fail">
                <bpmn:conditionExpression>=kind = "error"</bpmn:conditionExpression>
              </bpmn:sequenceFlow>
              <bpmn:endEvent id="Fail">
                <bpmn:incoming>ToFail</bpmn:incoming>
                <bpmn:errorEventDefinition id="FailError" errorRef="Error_Failed" />
              </bpmn:endEvent>
              <bpmn:sequenceFlow id="ToWarn" sourceRef="Choice" targetRef="Warn">
                <bpmn:conditionExpression>=kind = "escalate"</bpmn:conditionExpression>
              </bpmn:sequenceFlow>
              <bpmn:intermediateThrowEvent id="Warn">
                <bpmn:incoming>ToWarn</bpmn:incoming>
                <bpmn:outgoing>ToAfterWarn</bpmn:outgoing>
                <bpmn:escalationEventDefinition id="WarnEscalation" escalationRef="Escalation_Warning" />
              </bpmn:intermediateThrowEvent>
              <bpmn:sequenceFlow id="ToAfterWarn" sourceRef="Warn" targetRef="AfterWarn" />
              <bpmn:userTask id="AfterWarn"><bpmn:incoming>ToAfterWarn</bpmn:incoming></bpmn:userTask>
            </bpmn:subProcess>
            <bpmn:boundaryEvent id="Failed" attachedToRef="Sub">
              <bpmn:outgoing>ToFailedEnd</bpmn:outgoing>
              <bpmn:errorEventDefinition id="FailedError" errorRef="Error_Failed" />
            </bpmn:boundaryEvent>
            <bpmn:sequenceFlow id="ToFailedEnd" sourceRef="Failed" targetRef="FailedEnd" />
            <bpmn:endEvent id="FailedEnd"><bpmn:incoming>ToFailedEnd</bpmn:incoming></bpmn:endEvent>
            <bpmn:boundaryEvent id="Warned" attachedToRef="Sub" cancelActivity="false">
              <bpmn:outgoing>ToNoted</bpmn:outgoing>
              <bpmn:escalationEventDefinition id="WarnedEscalation" escalationRef="Escalation_Warning" />
            </bpmn:boundaryEvent>
            <bpmn:sequenceFlow id="ToNoted" sourceRef="Warned" targetRef="Noted" />
            <bpmn:userTask id="Noted"><bpmn:incoming>ToNoted</bpmn:incoming></bpmn:userTask>
            <bpmn:sequenceFlow id="ToEnd" sourceRef="Sub" targetRef="End" />
            <bpmn:endEvent id="End"><bpmn:incoming>ToEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
          <bpmn:process id="Messages" isExecutable="true">
            <bpmn:startEvent id="MStart"><bpmn:outgoing>ToFork</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToFork" sourceRef="MStart" targetRef="Fork" />
            <bpmn:parallelGateway id="Fork">
              <bpmn:incoming>ToFork</bpmn:incoming>
              <bpmn:outgoing>ToCatch</bpmn:outgoing>
              <bpmn:outgoing>ToSender</bpmn:outgoing>
            </bpmn:parallelGateway>
            <bpmn:sequenceFlow id="ToCatch" sourceRef="Fork" targetRef="Catch" />
            <bpmn:intermediateCatchEvent id="Catch">
              <bpmn:incoming>ToCatch</bpmn:incoming>
              <bpmn:outgoing>ToCaught</bpmn:outgoing>
              <bpmn:messageEventDefinition id="CatchGo" messageRef="Message_Go" />
            </bpmn:intermediateCatchEvent>
            <bpmn:sequenceFlow id="ToCaught" sourceRef="Catch" targetRef="Caught" />
            <bpmn:endEvent id="Caught"><bpmn:incoming>ToCaught</bpmn:incoming></bpmn:endEvent>
            <bpmn:sequenceFlow id="ToSender" sourceRef="Fork" targetRef="Sender" />
            <bpmn:subProcess id="Sender">
              <bpmn:incoming>ToSender</bpmn:incoming>
              <bpmn:startEvent id="SenderStart"><bpmn:outgoing>ToSend</bpmn:outgoing></bpmn:startEvent>
              <bpmn:sequenceFlow id="ToSend" sourceRef="SenderStart" targetRef="Send" />
              <bpmn:intermediateThrowEvent id="Send">
                <bpmn:incoming>ToSend</bpmn:incoming>
                <bpmn:outgoing>ToSent</bpmn:outgoing>
                <bpmn:messageEventDefinition id="SendGo" messageRef="Message_Go" />
              </bpmn:intermediateThrowEvent>
              <bpmn:sequenceFlow id="ToSent" sourceRef="Send" targetRef="Sent" />
              <bpmn:endEvent id="Sent"><bpmn:incoming>ToSent</bpmn:incoming></bpmn:endEvent>
            </bpmn:subProcess>
          </bpmn:process>
          <bpmn:error id="Error_Failed" name="Error_Failed" errorCode="failed" />
          <bpmn:escalation id="Escalation_Warning" name="Escalation_Warning" escalationCode="warning" />
          <bpmn:message id="Message_Go" name="Message_Go" />
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }
    let(:execution) { context.start(process_id: "Throws") }
    let(:sub) { execution.child_by_step_id("Sub") }
    let(:gate) { sub.child_by_step_id("Gate") }

    describe "an error end event inside a subprocess" do
      before { gate.signal(kind: "error") }

      it "should be caught by the error boundary event on the subprocess" do
        _(sub).must_be :terminated?
        _(execution.child_by_step_id("FailedEnd")).must_be :completed?
        _(execution.child_by_step_id("End")).must_be_nil
        _(execution).must_be :completed?
      end

      # The host's end terminates its waiting boundary events, but not the
      # one that fired.
      it "should complete the boundary event that fired" do
        _(execution.child_by_step_id("Failed")).must_be :completed?
        _(execution.child_by_step_id("Warned")).must_be :terminated?
      end
    end

    describe "an escalation thrown inside a subprocess" do
      before { gate.signal(kind: "escalate") }

      it "should be caught by the non-interrupting boundary event on the subprocess" do
        _(execution.child_by_step_id("Noted")).must_be :waiting?
        _(sub.child_by_step_id("AfterWarn")).must_be :waiting?
        _(sub).wont_be :ended?
      end

      # As in Zeebe, a non-interrupting boundary event stays armed while its
      # host is active.
      it "should catch it again" do
        sub.child_by_step_id("AfterWarn").throw_escalation("Escalation_Warning")
        _(execution.children_by_step_id("Noted").count(&:waiting?)).must_equal 2
        _(execution.children_by_step_id("Warned").count(&:waiting?)).must_equal 1
      end
    end

    describe "an error thrown at a task" do
      before { gate.throw_error("Anything") }

      it "should be caught by a boundary event on the task with no error ref" do
        _(gate).must_be :terminated?
        _(sub.child_by_step_id("GateFailed")).must_be :completed?
        _(sub).must_be :completed?
        _(execution.child_by_step_id("End")).must_be :completed?
        _(execution.child_by_step_id("Failed")).must_be :terminated?
      end
    end

    it "should send a message thrown in a subprocess to a catcher elsewhere in the process" do
      messages = context.start(process_id: "Messages")
      _(messages.child_by_step_id("Catch")).must_be :completed?
      _(messages.child_by_step_id("Caught")).must_be :completed?
      _(messages).must_be :completed?
    end
  end
end
