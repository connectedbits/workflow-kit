# frozen_string_literal: true

require "test_helper"

module BPMN
  describe "loading" do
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

    it "should load an ad-hoc subprocess" do
      _(context.process_by_id("Loading").element_by_id("AdHoc")).must_be_kind_of AdHocSubProcess
    end

    it "should leave a service task with no task type waiting when run" do
      service = context.start.child_by_step_id("Service")
      service.run
      _(service).must_be :waiting?
    end
  end
end
