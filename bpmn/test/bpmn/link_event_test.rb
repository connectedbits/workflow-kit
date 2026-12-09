# frozen_string_literal: true

require "test_helper"

module BPMN
  # As in Zeebe, a link throw event goes on at the link catch event of the
  # same name in its scope, as if a flow joined them.
  describe LinkEventDefinition do
    def model(body, executable: true)
      <<~XML
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
          <bpmn:process id="P" isExecutable="#{executable}">#{body}</bpmn:process>
        </bpmn:definitions>
      XML
    end

    def throw_link(id, name) = %(<bpmn:intermediateThrowEvent id="#{id}"><bpmn:linkEventDefinition name="#{name}" /></bpmn:intermediateThrowEvent>)
    def catch_link(id, name) = %(<bpmn:intermediateCatchEvent id="#{id}"><bpmn:linkEventDefinition name="#{name}" /></bpmn:intermediateCatchEvent>)
    def flow(from, to, condition = nil) = %(<bpmn:sequenceFlow id="#{from}_#{to}" sourceRef="#{from}" targetRef="#{to}">#{"<bpmn:conditionExpression>#{condition}</bpmn:conditionExpression>" if condition}</bpmn:sequenceFlow>)

    # Review, and while it isn't approved, link back to review again.
    let(:loop_back) do
      model(<<~XML)
        <bpmn:startEvent id="Start" />
        #{catch_link("Again", "review")}
        <bpmn:userTask id="Review" />
        <bpmn:exclusiveGateway id="Approved" />
        #{throw_link("Retry", "review")}
        <bpmn:endEvent id="Done" />
        #{flow("Start", "Review")}
        #{flow("Again", "Review")}
        #{flow("Review", "Approved")}
        #{flow("Approved", "Done", "=approved")}
        #{flow("Approved", "Retry", "=not(approved)")}
      XML
    end

    it "should go on at the catch event with the link's name" do
      execution = BPMN.new(loop_back).start
      execution.child_by_step_id("Review").signal(approved: false)
      _(execution.child_by_step_id("Retry")).must_be :completed?
      _(execution.child_by_step_id("Again")).must_be :completed?
      _(execution.children_by_step_id("Review").map(&:status)).must_equal %w[completed waiting]

      execution.child_by_step_id("Review").signal(approved: true)
      _(execution).must_be :completed?
    end

    it "should go only within its scope" do
      sub = <<~XML
        <bpmn:startEvent id="Start" />
        <bpmn:subProcess id="Sub">
          <bpmn:startEvent id="SubStart" />
          #{throw_link("Jump", "out")}
          #{flow("SubStart", "Jump")}
        </bpmn:subProcess>
        #{catch_link("Land", "out")}
        <bpmn:endEvent id="End" />
        #{flow("Start", "Sub")}
        #{flow("Land", "End")}
      XML
      error = _ { BPMN.new(model(sub)) }.must_raise InvalidDefinitions
      _(error.message).must_equal 'IntermediateThrowEvent Jump: its link "out" has no link catch event of that name in SubProcess Sub.'
    end

    it "should refuse two catch events with one name, as Zeebe does" do
      error = _ { BPMN.new(model(catch_link("A", "x") + catch_link("B", "x"))) }.must_raise InvalidDefinitions
      _(error.message).must_equal 'Process P: more than one link catch event is named "x".'
    end

    it "should load links in a process that isn't executable whatever they name" do
      _(BPMN.new(model(throw_link("T", "nowhere"), executable: false)).processes.size).must_equal 1
    end
  end
end
