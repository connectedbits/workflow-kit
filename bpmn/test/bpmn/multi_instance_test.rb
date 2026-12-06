# frozen_string_literal: true

require "test_helper"

module BPMN
  # Multi-instance activities, as in Zeebe: one instance per item of the
  # input collection, in parallel or in sequence, each with the item and
  # its loopCounter local to it, collecting outputElement into
  # outputCollection in the items' order.
  describe "multi-instance" do
    def sources(activity)
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Loop" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToEach</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToEach" sourceRef="Start" targetRef="Each" />
            #{activity}
            <bpmn:sequenceFlow id="ToAfter" sourceRef="Each" targetRef="After" />
            <bpmn:userTask id="After"><bpmn:incoming>ToAfter</bpmn:incoming></bpmn:userTask>
          </bpmn:process>
        </bpmn:definitions>
      XML
    end

    def loop_characteristics(sequential: false, condition: nil, output: %(outputCollection="decisions" outputElement="=decision"))
      <<~XML
        <bpmn:multiInstanceLoopCharacteristics isSequential="#{sequential}">
          <bpmn:extensionElements>
            <zeebe:loopCharacteristics inputCollection="=reviewers" inputElement="reviewer" #{output} />
          </bpmn:extensionElements>
          #{"<bpmn:completionCondition>#{condition}</bpmn:completionCondition>" if condition}
        </bpmn:multiInstanceLoopCharacteristics>
      XML
    end

    def review(**options)
      sources(<<~XML)
        <bpmn:userTask id="Each">
          <bpmn:incoming>ToEach</bpmn:incoming>
          <bpmn:outgoing>ToAfter</bpmn:outgoing>
          #{loop_characteristics(**options)}
        </bpmn:userTask>
      XML
    end

    def start(xml, reviewers: %w[ann bob cat])
      BPMN.new(xml).start(variables: { reviewers: reviewers })
    end

    let(:execution) { start(review) }
    let(:body) { execution.child_by_step_id("Each") }

    def instance(execution, reviewer)
      execution.child_by_step_id("Each").children.find { |child| child.variables["reviewer"] == reviewer }
    end

    describe "in parallel" do
      it "should start an instance per item, with the item and loopCounter" do
        _(body.children.map { |child| [child.variables["reviewer"], child.variables["loopCounter"]] }).must_equal [["ann", 1], ["bob", 2], ["cat", 3]]
        _(execution.waiting_tasks.length).must_equal 3
      end

      it "should collect the outputs in the items' order and move on when all are done" do
        instance(execution, "cat").signal(decision: "maybe")
        instance(execution, "ann").signal(decision: "yes")
        _(execution.child_by_step_id("After")).must_be_nil
        instance(execution, "bob").signal(decision: "no")
        _(execution.child_by_step_id("After")).must_be :waiting?
        _(body).must_be :completed?
        _(execution.variables["decisions"]).must_equal %w[yes no maybe]
      end

      it "should keep the item and loopCounter local" do
        execution.waiting_tasks.each { |task| task.signal(decision: "ok") }
        _(execution.variables).wont_include "reviewer"
        _(execution.variables).wont_include "loopCounter"
      end

      it "should continue after restoring" do
        instance(execution, "ann").signal(decision: "yes")
        restored = BPMN.new(review).restore(execution.serialize)
        %w[bob cat].each { |name| instance(restored, name).signal(decision: name) }
        _(restored.variables["decisions"]).must_equal %w[yes bob cat]
        _(restored.child_by_step_id("After")).must_be :waiting?
      end
    end

    it "should run one instance at a time in sequence" do
      execution = start(review(sequential: true))
      %w[ann bob cat].each do |name|
        _(execution.waiting_tasks.map { |task| task.variables["reviewer"] }).must_equal [name]
        execution.waiting_tasks.first.signal(decision: name.upcase)
      end
      _(execution.variables["decisions"]).must_equal %w[ANN BOB CAT]
      _(execution.child_by_step_id("After")).must_be :waiting?
    end

    it "should stop when the completion condition is met" do
      execution = start(review(condition: "=numberOfCompletedInstances &gt;= 2"))
      instance(execution, "bob").signal(decision: "no")
      instance(execution, "ann").signal(decision: "yes")
      _(instance(execution, "cat")).must_be :terminated?
      _(execution.child_by_step_id("After")).must_be :waiting?
      _(execution.variables["decisions"]).must_equal ["yes", "no", nil]
    end

    it "should attach boundary events to the whole, interrupting every instance" do
      xml = review.sub("</bpmn:process>", <<~XML + "</bpmn:process>").sub("</bpmn:definitions>", %(<bpmn:message id="Message_Stop" name="Stop" /></bpmn:definitions>))
        <bpmn:boundaryEvent id="Stopped" attachedToRef="Each">
          <bpmn:outgoing>ToStoppedEnd</bpmn:outgoing>
          <bpmn:messageEventDefinition id="StopMessage" messageRef="Message_Stop" />
        </bpmn:boundaryEvent>
        <bpmn:sequenceFlow id="ToStoppedEnd" sourceRef="Stopped" targetRef="StoppedEnd" />
        <bpmn:endEvent id="StoppedEnd"><bpmn:incoming>ToStoppedEnd</bpmn:incoming></bpmn:endEvent>
      XML
      execution = start(xml)
      _(execution.children_by_step_id("Stopped").length).must_equal 1
      execution.throw_message("Stop")
      _(execution.child_by_step_id("Each").children.map(&:status)).must_equal %w[terminated terminated terminated]
      _(execution).must_be :completed?
    end

    it "should pass straight through an empty collection" do
      execution = start(review, reviewers: [])
      _(execution.child_by_step_id("Each")).must_be :completed?
      _(execution.child_by_step_id("After")).must_be :waiting?
      _(execution.variables["decisions"]).must_equal []
    end

    it "should run script tasks and subprocesses per item" do
      xml = sources(<<~XML)
        <bpmn:subProcess id="Each">
          <bpmn:incoming>ToEach</bpmn:incoming>
          <bpmn:outgoing>ToAfter</bpmn:outgoing>
          #{loop_characteristics(sequential: true, output: %(outputCollection="greetings" outputElement="=greeting"))}
          <bpmn:startEvent id="EachStart"><bpmn:outgoing>ToGreet</bpmn:outgoing></bpmn:startEvent>
          <bpmn:sequenceFlow id="ToGreet" sourceRef="EachStart" targetRef="Greet" />
          <bpmn:scriptTask id="Greet">
            <bpmn:extensionElements><zeebe:script expression="=&quot;hi &quot; + reviewer" resultVariable="greeting" /></bpmn:extensionElements>
            <bpmn:incoming>ToGreet</bpmn:incoming>
          </bpmn:scriptTask>
        </bpmn:subProcess>
      XML
      execution = start(xml, reviewers: %w[ann bob])
      2.times { execution.run_automated_tasks }
      _(execution.variables["greetings"]).must_equal ["hi ann", "hi bob"]
      _(execution.child_by_step_id("After")).must_be :waiting?
    end
  end
end
