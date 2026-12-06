# frozen_string_literal: true

require "test_helper"

module BPMN
  # As in Zeebe: an error nothing catches raises an incident where it was
  # thrown, and the process stops there instead of going on.
  describe "incidents" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Failing" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToWork</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToWork" sourceRef="Start" targetRef="Work" />
            <bpmn:userTask id="Work"><bpmn:incoming>ToWork</bpmn:incoming><bpmn:outgoing>ToFail</bpmn:outgoing></bpmn:userTask>
            <bpmn:sequenceFlow id="ToFail" sourceRef="Work" targetRef="Fail" />
            <bpmn:endEvent id="Fail">
              <bpmn:incoming>ToFail</bpmn:incoming>
              <bpmn:errorEventDefinition id="FailError" errorRef="Error_Failed" />
            </bpmn:endEvent>
          </bpmn:process>
          <bpmn:process id="Caller" isExecutable="true">
            <bpmn:startEvent id="CallerStart"><bpmn:outgoing>ToCall</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToCall" sourceRef="CallerStart" targetRef="Call" />
            <bpmn:callActivity id="Call">
              <bpmn:extensionElements><zeebe:calledElement processId="Failing" /></bpmn:extensionElements>
              <bpmn:incoming>ToCall</bpmn:incoming>
            </bpmn:callActivity>
            <bpmn:boundaryEvent id="CallFailed" attachedToRef="Call">
              <bpmn:outgoing>ToRecover</bpmn:outgoing>
              <bpmn:errorEventDefinition id="CallFailedError" errorRef="Error_Failed" />
            </bpmn:boundaryEvent>
            <bpmn:sequenceFlow id="ToRecover" sourceRef="CallFailed" targetRef="Recover" />
            <bpmn:userTask id="Recover"><bpmn:incoming>ToRecover</bpmn:incoming></bpmn:userTask>
          </bpmn:process>
          <bpmn:error id="Error_Failed" name="Failed" errorCode="failed" />
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }
    let(:execution) { context.start(process_id: "Failing") }
    let(:work) { execution.child_by_step_id("Work") }

    before do
      @events = []
      @listener = BPMN.config.listener
      BPMN.config.listener = ->(args) { @events << args }
    end

    after { BPMN.config.listener = @listener }

    describe "from an error end event" do
      before { work.signal }

      let(:fail) { execution.child_by_step_id("Fail") }

      it "should stop the process at the end event" do
        _(fail).wont_be :ended?
        _(execution).wont_be :ended?
        _(execution.incidents).must_equal [fail]
        _(fail.incident["error_name"]).must_equal "failed" # its errorCode, as Zeebe throws it
      end

      it "should tell the listener" do
        type, details = @events.find { |type, _| type == :incident_raised }
        _(type).must_equal :incident_raised
        _(details[:execution]).must_equal fail
      end

      it "should keep the incident through serialization" do
        restored = BPMN.new(sources).restore(execution.serialize)
        _(restored.incidents.map { |incident| incident.step.id }).must_equal %w[Fail]
      end
    end

    describe "from a task" do
      before { work.throw_error("Unknown") }

      it "should leave the task waiting with the incident" do
        _(work).must_be :waiting?
        _(work.incident["error_name"]).must_equal "Unknown"
      end

      it "should clear the incident when the task is signaled" do
        work.signal
        _(work.incident).must_be_nil
        _(execution.child_by_step_id("Fail").incident).wont_be_nil
      end
    end

    it "should let a boundary event on a call activity catch an error from the called process" do
      caller = context.start(process_id: "Caller")
      caller.child_by_step_id("Call").child_by_step_id("Work").signal
      _(caller.child_by_step_id("Call")).must_be :terminated?
      _(caller.child_by_step_id("Recover")).must_be :waiting?
      _(caller.incidents).must_be_empty
    end
  end
end
