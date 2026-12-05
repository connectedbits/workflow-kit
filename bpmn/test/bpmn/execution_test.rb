# frozen_string_literal: true

require "test_helper"

module BPMN
  describe Execution do
    let(:sources) { fixture_source("execution_test.bpmn") }
    let(:context) { Context.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("Process") }
      let(:start_event) { process.element_by_id("Start") }
      let(:task) { process.element_by_id("Task") }
      let(:catch_event) { process.element_by_id("Catch") }
      let(:end_event) { process.element_by_id("End") }
      let(:sub_process) { process.element_by_id("SubProcess") }
      let(:sub_start_event) { sub_process.element_by_id("SubStart") }
      let(:sub_task) { sub_process.element_by_id("SubTask") }
      let(:sub_end_event) { sub_process.element_by_id("SubEnd") }

      it "should parse the process" do
        _(process).wont_be_nil
        _(start_event).wont_be_nil
        _(task).wont_be_nil
        _(catch_event).wont_be_nil
        _(end_event).wont_be_nil
        _(sub_process).wont_be_nil
        _(sub_start_event).wont_be_nil
        _(sub_task).wont_be_nil
        _(sub_end_event).wont_be_nil
      end

      it "should have pretty inspect" do
        _(process.inspect).wont_be_nil
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:start_event) { execution.child_by_step_id("Start") }
      let(:task) { execution.child_by_step_id("Task") }
      let(:catch_event) { execution.child_by_step_id("Catch") }
      let(:end_event) { execution.child_by_step_id("End") }
      let(:sub_process) { execution.child_by_step_id("SubProcess") }
      let(:sub_start_event) { sub_process.child_by_step_id("SubStart") }
      let(:sub_task) { sub_process.child_by_step_id("SubTask") }
      let(:sub_end_event) { sub_process.child_by_step_id("SubEnd") }

      it "should start the process" do
        _(execution.started?).must_equal true
        _(start_event.ended?).must_equal true
        _(task.waiting?).must_equal true
        _(catch_event.waiting?).must_equal true
      end

      it "should handle nil expressions" do
        _(execution.evaluate_expression(nil)).must_be_nil
      end

      describe :catch_and_bypass do
        before { catch_event.signal }

        it "should end the process" do
          _(execution.completed?).must_equal true
          _(task.terminated?).must_equal true
          _(catch_event.ended?).must_equal true
          _(sub_process).must_be_nil
        end
      end

      describe :execute_sub_process do
        before { task.signal }

        it "should start the sub process" do
          _(sub_process.started?).must_equal true
          _(sub_task.waiting?).must_equal true
          _(catch_event.terminated?).must_equal true
        end

        describe :signal_sub do
          before { sub_task.signal }

          it "should end the process" do
            _(execution.ended?).must_equal true
            _(sub_process.ended?).must_equal true
            _(end_event).wont_be_nil
          end
        end
      end
    end

    describe "without Time.zone" do
      around_zone = lambda do |&block|
        zone_default = Time.zone_default
        Time.zone_default = nil
        Time.use_zone(nil) { block.call }
      ensure
        Time.zone_default = zone_default
      end

      it "should start and stamp times, as outside Rails" do
        around_zone.call do
          _(Time.zone).must_be_nil
          execution = context.start
          _(execution.started?).must_equal true
          _(execution.started_at).must_be_kind_of Time
        end
      end
    end

    describe :serialization do
      before { @execution = context.start(variables: { "foo": "bar" }) }

      let(:execution) { @execution }
      let(:start_event) { execution.child_by_step_id("Start") }
      let(:task) { execution.child_by_step_id("Task") }
      let(:catch_event) { execution.child_by_step_id("Catch") }
      let(:end_event) { execution.child_by_step_id("End") }
      let(:sub_process) { execution.child_by_step_id("SubProcess") }
      let(:sub_start_event) { sub_process.child_by_step_id("SubStart") }
      let(:sub_task) { sub_process.child_by_step_id("SubTask") }
      let(:sub_end_event) { sub_process.child_by_step_id("SubEnd") }

      it "should start the process" do
        _(execution.started?).must_equal true
        _(start_event.ended?).must_equal true
        _(task.waiting?).must_equal true
        _(catch_event.waiting?).must_equal true
      end

      describe :serialize do
        let(:json) { @json }

        before { @json = execution.serialize }

        it "must serialize the execution tree" do
          _(json).wont_be_nil
          parsed_json = JSON.parse(json)
          _(parsed_json["variables"]).must_equal({ "foo" => "bar" })
        end

        describe :deserialize do
          before { @restored_execution = context.restore(json) }

          let(:restored_execution) { @restored_execution }

          it "should deserialize the execution tree" do
            _(restored_execution.id).must_equal execution.id
            _(restored_execution.status).must_equal execution.status
            _(restored_execution.step.id).must_equal execution.step.id
            _(restored_execution.children.length).must_equal execution.children.length
            _(restored_execution.variables).must_equal execution.variables
          end

          it "should be lossless" do
            _(restored_execution.serialize).must_equal execution.serialize
          end
        end
      end
    end

    describe "a long-running instance" do
      it "should not slow down step by step as its history grows" do
        xml = <<~XML
          <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="d">
            <bpmn:process id="P" isExecutable="true">
              <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
              <bpmn:exclusiveGateway id="Join"><bpmn:incoming>f1</bpmn:incoming><bpmn:incoming>again</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing></bpmn:exclusiveGateway>
              <bpmn:userTask id="Work"><bpmn:incoming>f2</bpmn:incoming><bpmn:outgoing>f3</bpmn:outgoing></bpmn:userTask>
              <bpmn:exclusiveGateway id="More" default="again"><bpmn:incoming>f3</bpmn:incoming><bpmn:outgoing>done</bpmn:outgoing><bpmn:outgoing>again</bpmn:outgoing></bpmn:exclusiveGateway>
              <bpmn:endEvent id="End"><bpmn:incoming>done</bpmn:incoming></bpmn:endEvent>
              <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Join" />
              <bpmn:sequenceFlow id="f2" sourceRef="Join" targetRef="Work" />
              <bpmn:sequenceFlow id="f3" sourceRef="Work" targetRef="More" />
              <bpmn:sequenceFlow id="done" sourceRef="More" targetRef="End"><bpmn:conditionExpression>=n &gt;= 300</bpmn:conditionExpression></bpmn:sequenceFlow>
              <bpmn:sequenceFlow id="again" sourceRef="More" targetRef="Join" />
            </bpmn:process>
          </bpmn:definitions>
        XML
        started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
        execution = BPMN.new(xml).start(variables: { n: 0 })
        300.times { |n| execution.waiting_tasks.first.signal(n: n + 1) }
        _(execution.completed?).must_equal true
        # Every step searched its siblings for the step it was attached to,
        # and those searches searched theirs: 300 took about 10 seconds.
        _(::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started).must_be :<, 2
      end
    end
  end
end
