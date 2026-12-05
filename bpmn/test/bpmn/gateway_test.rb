# frozen_string_literal: true

require "test_helper"

module BPMN

  describe ExclusiveGateway do
    let(:sources) { fixture_source("exclusive_gateway_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("ExclusiveGatewayTest") }
      let(:exclusive_gateway) { process.element_by_id("ExclusiveGateway") }
      let(:flow_ok) { process.element_by_id("FlowOK") }
      let(:flow_not_ok) { process.element_by_id("FlowNotOK") }
      let(:flow_default)  { process.element_by_id("FlowDefault") }

      it "should parse the gateway" do
        _(exclusive_gateway).wont_be_nil
        _(exclusive_gateway.default).wont_be_nil
        _(flow_ok).wont_be_nil
        _(flow_not_ok).wont_be_nil
        _(flow_default).wont_be_nil
      end
    end

    describe :execution do
      let(:execution) { @execution }
      let(:exclusive_gateway) { execution.child_by_step_id("ExclusiveGateway") }
      let(:end_ok) { execution.child_by_step_id("EndOK") }
      let(:end_not_ok) { execution.child_by_step_id("EndNotOK") }
      let(:end_default) { execution.child_by_step_id("EndDefault") }

      describe :happy_path do
        before { @execution = context.start(variables: { action: "ok" }) }

        it "should complete ok" do
          _(execution.ended?).must_equal true
          _(end_ok).wont_be_nil
          _(end_not_ok).must_be_nil
          _(end_default).must_be_nil
        end
      end

      describe :default_path do
        before { @execution = context.start(variables: { action: "¯\_(ツ)_/¯" }) }

        it "should complete ok" do
          _(execution.ended?).must_equal true
          _(end_ok).must_be_nil
          _(end_not_ok).must_be_nil
          _(end_default).wont_be_nil
        end
      end
    end
  end

  describe ParallelGateway do
    let(:sources) { fixture_source("parallel_gateway_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("ParallelGatewayTest") }
      let(:split) { process.element_by_id("Split") }
      let(:join) { process.element_by_id("Join") }
      let(:task_a) { process.element_by_id("TaskA") }
      let(:task_b) { process.element_by_id("TaskB") }

      it "should parse the gateway" do
        _(split).wont_be_nil
        _(join).wont_be_nil
        _(task_a).wont_be_nil
        _(task_b).wont_be_nil
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:split) { execution.child_by_step_id("Split") }
      let(:join) { execution.child_by_step_id("Join") }
      let(:task_a) { execution.child_by_step_id("TaskA") }
      let(:task_b) { execution.child_by_step_id("TaskB") }

      it "should diverge at the first gateway" do
        _(split.ended?).must_equal true
        _(join).must_be_nil
        _(execution.children.count).must_equal 4
      end

      describe :converging do
        before { task_a.signal }

        it "should wait when first token arrives" do
          _(task_a.ended?).must_equal true
          _(task_b.ended?).must_equal false
          _(join.ended?).must_equal false
        end

        describe :join do
          before { task_b.signal }

          it "should continue from join gateway" do
            _(execution.ended?).must_equal true
            _(task_a.ended?).must_equal true
            _(task_b.ended?).must_equal true
            _(join.ended?).must_equal true
          end
        end
      end
    end

    # The first branch reaches its end event while the split is still taking
    # its flows, before the second branch exists.
    describe "when one branch ends right away" do
      let(:sources) { fixture_source("parallel_gateway_early_end_test.bpmn") }

      before { @execution = context.start }

      let(:execution) { @execution }
      let(:task_b) { execution.child_by_step_id("TaskB") }

      it "should keep the other branch running" do
        _(execution.ended?).must_equal false
        _(execution.child_by_step_id("EndA").completed?).must_equal true
        _(task_b.waiting?).must_equal true
      end

      it "should end the process when the other branch ends" do
        task_b.signal
        _(execution.completed?).must_equal true
        _(execution.child_by_step_id("EndB").completed?).must_equal true
      end
    end
  end

  describe EventBasedGateway do
    let(:sources) { fixture_source("event_based_gateway_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("EventBasedGatewayTest") }
      let(:gateway) { process.element_by_id("EventBasedGateway") }
      let(:message_event) { process.element_by_id("MessageEvent") }
      let(:timer_event) { process.element_by_id("TimerEvent") }
      let(:end_message) { process.element_by_id("EndMessage") }
      let(:end_timer) { process.element_by_id("EndTimer") }

      it "should parse the gateway" do
        _(gateway).wont_be_nil
        _(message_event).wont_be_nil
        _(timer_event).wont_be_nil
        _(end_message).wont_be_nil
        _(end_timer).wont_be_nil
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:gateway) { execution.child_by_step_id("EventBasedGateway") }
      let(:message_event) { execution.child_by_step_id("MessageEvent") }
      let(:timer_event) { execution.child_by_step_id("TimerEvent") }
      let(:end_message) { execution.child_by_step_id("EndMessage") }
      let(:end_timer) { execution.child_by_step_id("EndTimer") }

      it "should diverge at the event gateway" do
        _(gateway.ended?).must_equal true
        _(message_event.ended?).must_equal false
        _(timer_event.ended?).must_equal false
      end

      describe :event_occurs do
        before { message_event.signal }

        it "should complete the process" do
          _(execution.ended?).must_equal true
          _(message_event.ended?).must_equal true
          _(timer_event.terminated?).must_equal true
          _(end_message.ended?).must_equal true
          _(end_timer).must_be_nil
        end
      end
    end

    # The message path continues to a task, so the process doesn't end there:
    # only the gateway can cancel the timer.
    describe "when the caught event's path continues" do
      let(:sources) { fixture_source("event_based_gateway_continues_test.bpmn") }

      before do
        @execution = context.start
        @execution.throw_message("Approved")
      end

      let(:execution) { @execution }
      let(:message_event) { execution.child_by_step_id("MessageEvent") }
      let(:timer_event) { execution.child_by_step_id("TimerEvent") }
      let(:review) { execution.child_by_step_id("Review") }

      it "should cancel the other waiting events" do
        _(execution.ended?).must_equal false
        _(message_event.completed?).must_equal true
        _(review.waiting?).must_equal true
        _(timer_event.terminated?).must_equal true
      end

      it "should not fire the canceled timer" do
        travel 1.hour do
          execution.check_expired_timers
        end
        _(execution.child_by_step_id("EndTimer")).must_be_nil
      end

      it "should not let a canceled timer be signaled" do
        _ { timer_event.signal(late: true) }.must_raise ExecutionError
        _(timer_event.variables).wont_include "late"
      end
    end

    # A host can deliver a buffered message as soon as its event waits, before
    # the gateway has created the events after it.
    describe "when an event is caught while the gateway is still creating events" do
      before do
        BPMN.config.listener = lambda do |(type, payload)|
          execution = payload[:execution]
          execution.signal if type == :execution_waited && execution.step.id == "MessageEvent"
        end
        @execution = context.start
      ensure
        BPMN.config.listener = nil
      end

      let(:execution) { @execution }
      let(:gateway) { execution.child_by_step_id("EventBasedGateway") }

      describe "and its path continues" do
        let(:sources) { fixture_source("event_based_gateway_continues_test.bpmn") }

        it "should not create the other events" do
          _(execution.ended?).must_equal false
          _(execution.child_by_step_id("MessageEvent").completed?).must_equal true
          _(execution.child_by_step_id("Review").waiting?).must_equal true
          _(execution.child_by_step_id("TimerEvent")).must_be_nil
          _(gateway.tokens_out).must_equal ["FlowToMessage"]
        end
      end

      describe "and its path ends" do
        it "should complete the process" do
          _(execution.completed?).must_equal true
          _(execution.child_by_step_id("EndMessage").completed?).must_equal true
          _(execution.child_by_step_id("TimerEvent")).must_be_nil
        end
      end
    end

    describe "when several timers have expired" do
      let(:sources) { fixture_source("event_based_gateway_timers_test.bpmn") }

      before do
        @execution = context.start
        travel 1.hour do
          @execution.check_expired_timers
        end
      end

      let(:execution) { @execution }

      it "should take the path of the timer that was due first" do
        _(execution.completed?).must_equal true
        _(execution.child_by_step_id("FastTimer").completed?).must_equal true
        _(execution.child_by_step_id("SlowTimer").terminated?).must_equal true
        _(execution.child_by_step_id("EndFast")).wont_be_nil
        _(execution.child_by_step_id("EndSlow")).must_be_nil
      end
    end
  end

  describe InclusiveGateway do
    let(:sources) { fixture_source("inclusive_gateway_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("InclusiveGatewayTest") }
      let(:split) { process.element_by_id("Split") }
      let(:join) { process.element_by_id("Join") }
      let(:receive_order) { process.element_by_id("ReceiveOrder") }
      let(:check_laptop_parts) { process.element_by_id("CheckLaptopParts") }
      let(:check_prices) { process.element_by_id("CheckPrices") }
      let(:check_printer_parts) { process.element_by_id("CheckPrinterParts") }

      it "should parse the gateway" do
        _(split).wont_be_nil
        _(join).wont_be_nil
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:split) { execution.child_by_step_id("Split") }
      let(:join) { execution.child_by_step_id("Join") }
      let(:receive_order) { execution.child_by_step_id("ReceiveOrder") }
      let(:check_laptop_parts) { execution.child_by_step_id("CheckLaptopParts") }
      let(:check_prices) { execution.child_by_step_id("CheckPrices") }
      let(:check_printer_parts) { execution.child_by_step_id("CheckPrinterParts") }

      it "should wait at receive order task" do
        _(receive_order.ended?).must_equal false
      end

      describe :first_path do
        before { receive_order.signal({ include_laptop_parts: true, include_printer_parts: false }) }

        it "should create correct task" do
          _(check_laptop_parts).wont_be_nil
          _(check_laptop_parts.ended?).must_equal false
          _(check_printer_parts).must_be_nil
          _(check_prices).must_be_nil
        end
      end

      describe :second_path do
        before { receive_order.signal({ include_laptop_parts: false, include_printer_parts: true }) }

        it "should create correct task" do
          _(check_laptop_parts).must_be_nil
          _(check_printer_parts).wont_be_nil
          _(check_prices).must_be_nil
        end
      end

      describe :default_path do
        before { receive_order.signal({ include_laptop_parts: false, include_printer_parts: false }) }

        it "should create the default task" do
          _(check_laptop_parts).must_be_nil
          _(check_printer_parts).must_be_nil
          _(check_prices).wont_be_nil
        end
      end

      describe :multiple_paths do
        before { receive_order.signal({ include_laptop_parts: true, include_printer_parts: true }) }

        it "should create the correct tasks" do
          _(check_laptop_parts).wont_be_nil
          _(check_printer_parts).wont_be_nil
          _(check_prices).must_be_nil
        end

        describe :resume_first do
          before { check_laptop_parts.signal }

          it "should wait at join gateway" do
            _(check_laptop_parts.ended?).must_equal true
            _(check_printer_parts.ended?).must_equal false
          end

          describe :resume_second do
            before { check_printer_parts.signal }

            it "should complete the process" do
              _(execution.ended?).must_equal true
              _(check_printer_parts.ended?).must_equal true
            end
          end
        end
      end
    end
  end
end
