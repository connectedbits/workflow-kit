# frozen_string_literal: true

require "test_helper"

module BPMN
  describe ConditionalEventDefinition do
    let(:sources) { fixture_source("conditional_event_defintion_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("ConditionalEventDefinitionTest") }
      let(:start_event) { process.element_by_id("Start") }

      it "should parse the terminate end event" do
        _(process).wont_be_nil
      end
    end
  end

  describe ErrorEventDefinition do
    let(:sources) { fixture_source("error_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("ErrorEventDefinitionTest") }
      let(:start_event) { process.element_by_id("Start") }
      let(:service_task) { process.element_by_id("ServiceTask") }
      let(:error_event) { process.element_by_id("Error") }
      let(:end_event) { process.element_by_id("End") }
      let(:end_failed_event) { process.element_by_id("EndFailed") }

      it "should parse the terminate end event" do
        _(error_event.error_event_definition.present?).must_equal true
      end
    end

    describe :execution do
      before { @execution = context.start(variables: { simulate_error: true }) }

      let(:execution) { @execution }
      let(:start_event) { execution.child_by_step_id("Start") }
      let(:service_task) { execution.child_by_step_id("ServiceTask") }
      let(:error_event) { execution.child_by_step_id("Error") }
      let(:end_event) { execution.child_by_step_id("End") }
      let(:end_failed_event) { execution.child_by_step_id("EndFailed") }

      it "should wait at the service task" do
        _(service_task.waiting?).must_equal true
      end

      describe :run_service do
        before { execution.throw_error("Error_Unavailable") }

        it "should throw and catch error" do
          _(execution.ended?).must_equal true
          _(service_task.terminated?).must_equal true
          _(end_event).must_be_nil
          _(end_failed_event.ended?).must_equal true
        end
      end
    end
  end

  describe MessageEventDefinition do
    let(:sources) { fixture_source("message_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("MessageEventDefinitionTest") }
      let(:start_event) { process.element_by_id("Start") }
      let(:catch_event) { process.element_by_id("Catch") }
      let(:host_task) { process.element_by_id("HostTask") }
      let(:boundary_event) { process.element_by_id("Boundary") }
      let(:throw_event) { process.element_by_id("Throw") }
      let(:end_event) { process.element_by_id("End") }

      it "should parse the terminate end event" do
        _(start_event.message_event_definitions.present?).must_equal true
        _(catch_event.message_event_definitions.present?).must_equal true
        _(boundary_event.message_event_definitions.present?).must_equal true
        _(throw_event.message_event_definitions.present?).must_equal true
        _(end_event.message_event_definitions.present?).must_equal true
      end
    end

    describe :execution do
      let(:execution) { @execution }
      let(:start_event) { execution.child_by_step_id("Start") }
      let(:catch_event) { execution.child_by_step_id("Catch") }
      let(:host_task) { execution.child_by_step_id("HostTask") }
      let(:boundary_event) { execution.child_by_step_id("Boundary") }
      let(:throw_event) { execution.child_by_step_id("Throw") }
      let(:end_event) { execution.child_by_step_id("End") }

      describe :start do
        before { @executions = context.start_with_message(message_name: message_name) }

        let(:executions) { @executions }
        let(:execution) { @executions.first }
        let(:message_name) { "Message_Start" }

        it "should return an array of matching executions" do
          _(executions.length).must_equal 1
          _(execution.started?).must_equal true
          _(catch_event.waiting?).must_equal true
        end

        describe :catch do
          before { execution.throw_message("Message_Catch", variables: { "hello": "world" }) }

          it "should invoke the waiting step" do
            _(catch_event.ended?).must_equal true
            _(execution.variables["hello"]).must_equal "world"
            _(host_task.waiting?).must_equal true
          end

          describe :boundary do
            before { execution.throw_message("Message_Boundary", variables: { "foo": "bar" }) }

            it "should terminate the host step" do
              _(boundary_event.ended?).must_equal true
              _(execution.variables["foo"]).must_equal "bar"
              _(host_task.terminated?).must_equal true
              _(end_event.ended?).must_equal true
            end
          end

          describe :throw do
            before { host_task.signal }

            it "should throw a message" do
              _(execution.ended?).must_equal true
              _(host_task.ended?).must_equal true
              _(boundary_event.terminated?).must_equal true
              _(end_event.ended?).must_equal true
            end
          end
        end

        describe :no_matches do
          let(:message_name) { "Message_NoMatch" }

          it "should not start any executions" do
            _(executions.present?).must_equal false
          end
        end
      end
    end
  end

  describe SignalEventDefinition do
    let(:sources) { fixture_source("signal_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("SignalEventDefinitionTest") }
      let(:catch_event) { process.element_by_id("CatchA") }
      let(:boundary_event) { process.element_by_id("Boundary") }
      let(:throw_event) { process.element_by_id("Throw") }
      let(:end_event) { context.process_by_id("SignalEndEventTest").element_by_id("EndSignal") }

      it "should parse the signal event definitions and wire their signals" do
        _(catch_event.is_signal?).must_equal true
        _(catch_event.signal_event_definitions.first.signal_ref).must_equal "Signal_Go"
        _(catch_event.signal_event_definitions.first.signal_id).must_equal "Signal_Go"
        _(catch_event.signal_event_definitions.first.signal_name).must_equal "Go"
        _(boundary_event.signal_event_definitions.first.signal_name).must_equal "Stop"
        _(throw_event.signal_event_definitions.first.signal_name).must_equal "Stop"
        _(end_event.signal_event_definitions.first.signal_name).must_equal "Done"
      end
    end

    describe :execution do
      before { @execution = context.start(process_id: "SignalEventDefinitionTest") }

      let(:execution) { @execution }
      let(:catch_a) { execution.child_by_step_id("CatchA") }
      let(:catch_b) { execution.child_by_step_id("CatchB") }
      let(:task_a) { execution.child_by_step_id("TaskA") }
      let(:host_task) { execution.child_by_step_id("HostTask") }
      let(:boundary_event) { execution.child_by_step_id("Boundary") }
      let(:task_stopped) { execution.child_by_step_id("TaskStopped") }
      let(:task_c) { execution.child_by_step_id("TaskC") }
      let(:throw_event) { execution.child_by_step_id("Throw") }
      let(:task_after_throw) { execution.child_by_step_id("TaskAfterThrow") }

      it "should wait at both catch events and record the signal names" do
        _(catch_a.waiting?).must_equal true
        _(catch_b.waiting?).must_equal true
        _(catch_a.signal_names).must_equal ["Go"]
        _(task_c.waiting?).must_equal true
      end

      it "should serialize and restore the signal names" do
        _(execution.as_json[:children].find { |child| child[:step_id] == "CatchA" }[:signal_names]).must_equal ["Go"]
        restored = context.restore(execution.serialize)
        _(restored.child_by_step_id("CatchA").signal_names).must_equal ["Go"]
      end

      describe :throw_signal do
        before { execution.throw_signal("Go", variables: { "hello": "world" }) }

        it "should trigger every waiting catch event for the signal" do
          _(catch_a.completed?).must_equal true
          _(catch_b.completed?).must_equal true
          _(execution.variables["hello"]).must_equal "world"
          _(task_a.waiting?).must_equal true
          _(host_task.waiting?).must_equal true
          _(boundary_event.waiting?).must_equal true
        end

        describe :intermediate_throw do
          before { task_c.signal }

          it "should be caught by the interrupting boundary event" do
            _(throw_event.completed?).must_equal true
            _(task_after_throw.waiting?).must_equal true
            _(boundary_event.ended?).must_equal true
            _(host_task.terminated?).must_equal true
            _(task_stopped.waiting?).must_equal true
            _(task_a.waiting?).must_equal true
          end
        end
      end

      describe :unmatched_signal do
        before { execution.throw_signal("Unknown") }

        it "should leave the catch events waiting" do
          _(catch_a.waiting?).must_equal true
          _(catch_b.waiting?).must_equal true
        end
      end

      describe :throw_before_catch_is_reached do
        before { task_c.signal }

        it "should not trigger catch events for other signals" do
          _(throw_event.completed?).must_equal true
          _(catch_a.waiting?).must_equal true
          _(catch_b.waiting?).must_equal true
          _(host_task).must_be_nil
        end
      end
    end

    describe :end_event do
      before { @execution = context.start(process_id: "SignalEndEventTest") }

      let(:execution) { @execution }
      let(:sub_process) { execution.child_by_step_id("SubProcess") }
      let(:sub_catch) { sub_process.child_by_step_id("SubCatch") }
      let(:work) { execution.child_by_step_id("Work") }

      it "should wait at the catch event in the subprocess" do
        _(sub_catch.waiting?).must_equal true
        _(sub_catch.signal_names).must_equal ["Done"]
      end

      describe :throw do
        before { work.signal }

        it "should trigger the catch event in the subprocess before ending" do
          _(sub_catch.completed?).must_equal true
          _(sub_process.child_by_step_id("SubTask")).wont_be_nil
          _(execution.completed?).must_equal true
        end
      end
    end

    describe :start do
      before { @executions = context.start_with_signal(signal_name: signal_name) }

      let(:executions) { @executions }
      let(:signal_name) { "Go" }

      it "should start each process with a matching signal start event" do
        _(executions.length).must_equal 1
        _(executions.first.step.id).must_equal "SignalStartEventTest"
        _(executions.first.child_by_step_id("StartedTask").waiting?).must_equal true
      end

      describe :no_matches do
        let(:signal_name) { "Unknown" }

        it "should not start any executions" do
          _(executions).must_be_empty
        end
      end
    end
  end

  describe EscalationEventDefinition do
    let(:sources) { fixture_source("escalation_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("EscalationEventDefinitionTest") }
      let(:escalation_event) { process.element_by_id("EscalationInterrupting") }
      let(:non_interrupting_event) { process.element_by_id("EscalationNonInterrupting") }

      it "should parse the escalation boundary events" do
        _(escalation_event.escalation_event_definition.present?).must_equal true
        _(non_interrupting_event.escalation_event_definition.present?).must_equal true
        _(non_interrupting_event.cancel_activity).must_equal false
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:service_task) { execution.child_by_step_id("ServiceTask") }
      let(:escalation_interrupting) { execution.child_by_step_id("EscalationInterrupting") }
      let(:escalation_non_interrupting) { execution.child_by_step_id("EscalationNonInterrupting") }
      let(:end_event) { execution.child_by_step_id("End") }
      let(:end_escalated_event) { execution.child_by_step_id("EndEscalated") }
      let(:handle_warning) { execution.child_by_step_id("HandleWarning") }
      let(:end_warning) { execution.child_by_step_id("EndWarning") }

      it "should wait at the service task" do
        _(service_task.waiting?).must_equal true
        _(escalation_interrupting.waiting?).must_equal true
        _(escalation_non_interrupting.waiting?).must_equal true
      end

      describe :interrupting_escalation do
        before { execution.throw_escalation("Escalation_Priority") }

        it "should catch the escalation and terminate the task" do
          _(execution.ended?).must_equal true
          _(service_task.terminated?).must_equal true
          _(end_event).must_be_nil
          _(end_escalated_event.ended?).must_equal true
        end
      end

      describe :non_interrupting_escalation do
        before { execution.throw_escalation("Escalation_Warning") }

        it "should catch the escalation without terminating the task" do
          _(service_task.waiting?).must_equal true
          _(handle_warning.waiting?).must_equal true
        end
      end

      describe :unmatched_escalation do
        before { execution.throw_escalation("Escalation_Unknown") }

        it "should silently continue without catching" do
          _(service_task.waiting?).must_equal true
          _(escalation_interrupting.waiting?).must_equal true
          _(escalation_non_interrupting.waiting?).must_equal true
        end
      end

      describe :happy_path do
        before { service_task.signal }

        it "should complete normally" do
          _(execution.ended?).must_equal true
          _(service_task.ended?).must_equal true
          _(end_event.ended?).must_equal true
          _(escalation_interrupting.terminated?).must_equal true
          _(escalation_non_interrupting.terminated?).must_equal true
        end
      end
    end
  end

  describe TerminateEventDefinition do
    let(:sources) { fixture_source("terminate_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("TerminateEventDefinitionTest") }
      let(:end_terminated_event) { process.element_by_id("EndTerminated") }

      it "should parse the terminate end event" do
        _(end_terminated_event.terminate_event_definition).wont_be_nil
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:start_event) { execution.step_by_element_id("Start") }
      let(:task_a) { execution.child_by_step_id("TaskA") }
      let(:task_b) { execution.child_by_step_id("TaskB") }
      let(:end_none_event) { execution.child_by_step_id("EndNone") }
      let(:end_terminated_event) { execution.child_by_step_id("EndTerminated") }

      it "should wait at two parallel tasks" do
        _(task_a.waiting?).must_equal true
      end

      describe :end_none do
        before { task_a.signal }

        it "should complete the process normally" do
          _(execution.completed?).must_equal true
          _(task_a.ended?).must_equal true
          _(task_b.terminated?).must_equal true
          _(end_none_event.completed?).must_equal true
          _(end_terminated_event).must_be_nil
        end
      end

      describe :terminate_path do
        before { task_b.signal }

        it "should complete the process normally" do
          _(execution.ended?).must_equal true
          _(task_a.terminated?).must_equal true
          _(task_b.ended?).must_equal true
          _(end_none_event).must_be_nil
          _(end_terminated_event.ended?).must_equal true
        end
      end
    end
  end

  describe TimerEventDefinition do
    let(:sources) { fixture_source("timer_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("TimerEventDefinitionTest") }
      let(:start_event) { process.element_by_id("Start") }
      let(:catch_event) { process.element_by_id("Catch") }
      let(:end_event) { process.element_by_id("End") }

      it "should parse the timers" do
        _(catch_event.timer_event_definition).wont_be_nil
        _(catch_event.timer_event_definition.time_duration).wont_be_nil
      end
    end

    describe :execution do
      let(:execution) { @execution }
      let(:catch_event) { execution.child_by_step_id("Catch") }

      before { @execution = context.start }

      it "should wait at catch event and set the timer" do
        _(catch_event.waiting?).must_equal true
        _(catch_event.timer_expires_at).wont_be_nil
      end

      describe :next_timer_expires_at do
        it "should return the timer expiration time" do
          _(execution.next_timer_expires_at).must_equal catch_event.timer_expires_at
        end
      end

      describe :before_timer_expiration do
        before do
          travel 15.seconds
          execution.check_expired_timers
        end

        it "should still be waiting" do
          _(catch_event.waiting?).must_equal true
        end
      end

      describe :after_timer_expiration do
        before do
          travel 35.seconds
          execution.check_expired_timers
        end

        it "should end the process" do
          _(catch_event.timer_expires_at < Time.zone.now).must_equal true
          _(execution.ended?).must_equal true
          _(catch_event.ended?).must_equal true
        end

        it "should return nil for next_timer_expires_at" do
          _(execution.next_timer_expires_at).must_be_nil
        end
      end
    end

    describe :boundary do
      let(:sources) { fixture_source("timer_boundary_event_test.bpmn") }
      let(:context) { BPMN.new(sources) }

      describe :definitions do
        let(:process) { context.process_by_id("TimerBoundaryEventTest") }
        let(:host_task) { process.element_by_id("HostTask") }
        let(:non_interrupting_event) { process.element_by_id("NonInterrupting") }
        let(:interrupting_event) { process.element_by_id("Interrupting") }

        it "should attach timer boundary events to host" do
          _(host_task.attachments.present?).must_equal true
          _(host_task.attachments).must_equal [non_interrupting_event, interrupting_event]
        end

        it "should parse timer event definitions" do
          _(non_interrupting_event.timer_event_definition).wont_be_nil
          _(non_interrupting_event.timer_event_definition.time_duration).must_equal "PT30M"
          _(interrupting_event.timer_event_definition).wont_be_nil
          _(interrupting_event.timer_event_definition.time_duration).must_equal "PT1H"
        end

        it "should parse cancel_activity" do
          _(non_interrupting_event.cancel_activity).must_equal false
          _(interrupting_event.cancel_activity).must_equal true
        end
      end

      describe :execution do
        before { @execution = context.start }

        let(:execution) { @execution }
        let(:host_task) { execution.child_by_step_id("HostTask") }
        let(:non_interrupting_event) { execution.child_by_step_id("NonInterrupting") }
        let(:interrupting_event) { execution.child_by_step_id("Interrupting") }

        it "should wait at host task with timers set" do
          _(execution.started?).must_equal true
          _(host_task.waiting?).must_equal true
          _(non_interrupting_event.waiting?).must_equal true
          _(non_interrupting_event.timer_expires_at).wont_be_nil
          _(interrupting_event.waiting?).must_equal true
          _(interrupting_event.timer_expires_at).wont_be_nil
        end

        it "should return earliest timer expiration" do
          _(execution.next_timer_expires_at).must_equal non_interrupting_event.timer_expires_at
        end

        describe :happy_path do
          before { host_task.signal }

          it "should complete the process and terminate boundary events" do
            _(execution.completed?).must_equal true
            _(host_task.completed?).must_equal true
            _(non_interrupting_event.terminated?).must_equal true
            _(interrupting_event.terminated?).must_equal true
          end
        end

        describe :before_timer_expiration do
          before do
            travel 15.minutes
            execution.check_expired_timers
          end

          it "should still be waiting" do
            _(host_task.waiting?).must_equal true
            _(non_interrupting_event.waiting?).must_equal true
            _(interrupting_event.waiting?).must_equal true
          end
        end

        describe :non_interrupting_timer_expiration do
          before do
            travel 35.minutes
            execution.check_expired_timers
          end

          it "should fire non-interrupting event without terminating host task" do
            _(host_task.waiting?).must_equal true
            _(non_interrupting_event.completed?).must_equal true
            _(interrupting_event.waiting?).must_equal true
          end
        end

        describe :interrupting_timer_expiration do
          before do
            travel 65.minutes
            execution.check_expired_timers
          end

          it "should fire interrupting event and terminate host task" do
            _(execution.ended?).must_equal true
            _(host_task.terminated?).must_equal true
            _(interrupting_event.ended?).must_equal true
          end
        end
      end
    end
  end
end
