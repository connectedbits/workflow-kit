# frozen_string_literal: true

require "test_helper"

module BPMN
  # How a task's result becomes variables.
  describe "task results" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Results" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToCheck</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToCheck" sourceRef="Start" targetRef="Check" />
            <bpmn:scriptTask id="Check">
              <bpmn:extensionElements><zeebe:script expression="=x &gt; 10" resultVariable="big" /></bpmn:extensionElements>
              <bpmn:incoming>ToCheck</bpmn:incoming>
              <bpmn:outgoing>ToReview</bpmn:outgoing>
            </bpmn:scriptTask>
            <bpmn:sequenceFlow id="ToReview" sourceRef="Check" targetRef="ReviewOrder" />
            <bpmn:userTask id="ReviewOrder"><bpmn:incoming>ToReview</bpmn:incoming></bpmn:userTask>
          </bpmn:process>
        </bpmn:definitions>
      XML
    end
    let(:execution) { BPMN.new(sources).start(variables: { x: 5 }) }
    let(:check) { execution.child_by_step_id("Check") }
    let(:review) { execution.child_by_step_id("ReviewOrder") }

    it "should complete a script task whose result is false, and keep it" do
      check.run
      _(check).must_be :completed?
      _(execution.variables["big"]).must_equal false
      _(review).must_be :waiting?
    end

    it "should merge a hash result into the variables" do
      check.run
      review.signal({ "approved" => true, "note" => "ok" })
      _(execution.variables.slice("approved", "note")).must_equal({ "approved" => true, "note" => "ok" })
    end

    it "should name any other result after the task" do
      check.run
      review.signal(5)
      _(execution.variables["review_order"]).must_equal 5
    end
  end
end
