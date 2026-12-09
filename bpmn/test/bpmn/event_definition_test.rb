# frozen_string_literal: true

require "test_helper"

module BPMN
  describe ConditionalEventDefinition do
    let(:sources) { fixture_source("conditional_event_definition_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definitions do
      let(:process) { context.process_by_id("ConditionalEventDefinitionTest") }
      let(:catch_event) { process.element_by_id("Catch") }
      let(:boundary_event) { process.element_by_id("Boundary") }

      it "should parse the conditions" do
        _(catch_event.conditional?).must_equal true
        _(catch_event.conditional_event_definition.condition).must_equal "=shall_pass = true"
        _(boundary_event.conditional?).must_equal true
        _(boundary_event.conditional_event_definition.condition).must_equal "=interrupt = true"
      end

      it "should parse the variable name and events" do
        _(catch_event.conditional_event_definition.variable_name).must_equal "shall_pass"
        _(catch_event.conditional_event_definition.variable_events).must_equal "create, update"
      end
    end

    describe :execution do
      before { @execution = context.start(variables: variables) }

      let(:variables) { {} }
      let(:execution) { @execution }
      let(:catch_event) { execution.child_by_step_id("Catch") }
      let(:host_task) { execution.child_by_step_id("HostTask") }
      let(:boundary_event) { execution.child_by_step_id("Boundary") }
      let(:update_a) { execution.child_by_step_id("UpdateA") }
      let(:update_b) { execution.child_by_step_id("UpdateB") }
      let(:end_event) { execution.child_by_step_id("End") }
      let(:end_interrupted_event) { execution.child_by_step_id("EndInterrupted") }

      it "should wait while the condition is false" do
        _(catch_event.waiting?).must_equal true
        _(update_a.waiting?).must_equal true
        _(host_task).must_be_nil
      end

      describe :signal_false do
        before { update_a.signal(shall_pass: false) }

        it "should keep waiting" do
          _(catch_event.waiting?).must_equal true
          _(host_task).must_be_nil
        end
      end

      describe :signal_true do
        before { update_a.signal(shall_pass: true) }

        it "should continue past the catch event" do
          _(catch_event.completed?).must_equal true
          _(host_task.waiting?).must_equal true
          _(boundary_event.waiting?).must_equal true
          _(update_b.waiting?).must_equal true
        end

        describe :interrupt do
          before { update_b.signal(interrupt: true) }

          it "should fire the boundary event and terminate the host task" do
            _(boundary_event).must_be :completed?
            _(host_task.terminated?).must_equal true
            _(end_interrupted_event.completed?).must_equal true
            _(end_event).must_be_nil
            _(execution).must_be :completed?
          end
        end

        describe :happy_path do
          before { host_task.signal }

          it "should complete normally and terminate the boundary event" do
            _(host_task.completed?).must_equal true
            _(boundary_event.terminated?).must_equal true
            _(end_event.completed?).must_equal true
            _(end_interrupted_event).must_be_nil
          end
        end
      end

      describe :check_conditions do
        before do
          execution.variables["shall_pass"] = true
          execution.check_conditions
        end

        it "should continue past the catch event" do
          _(catch_event.completed?).must_equal true
          _(host_task.waiting?).must_equal true
        end
      end

      describe :already_true do
        let(:variables) { { shall_pass: true } }

        it "should not wait at the catch event" do
          _(catch_event.completed?).must_equal true
          _(host_task.waiting?).must_equal true
          _(boundary_event.waiting?).must_equal true
        end
      end

      describe :boundary_already_true do
        let(:variables) { { shall_pass: true, interrupt: true } }

        it "should interrupt the host task as soon as it starts" do
          _(host_task.terminated?).must_equal true
          _(boundary_event).must_be :completed?
          _(end_interrupted_event.completed?).must_equal true
          _(end_event).must_be_nil
          _(execution.child_by_step_id("UpdateA").waiting?).must_equal true
          _(execution.ended?).must_equal false
        end
      end

      describe :restored do
        let(:restored) { BPMN.new(sources).restore(execution.serialize) }

        before { restored.child_by_step_id("UpdateA").signal(shall_pass: true) }

        it "should check conditions after restore" do
          _(restored.child_by_step_id("Catch").completed?).must_equal true
          _(restored.child_by_step_id("HostTask").waiting?).must_equal true
          _(catch_event.waiting?).must_equal true
        end
      end
    end

    describe :start do
      let(:sources) { fixture_source("conditional_start_event_test.bpmn") }

      it "should not start from a conditional start event without a condition check" do
        error = _ { context.start(process_id: "ConditionalStartEventTest") }.must_raise ExecutionError
        _(error.message).must_match(/ConditionalStartEventTest has no start event without an event definition/)
      end

      it "should not call a process whose only start event is conditional" do
        error = _ { context.start(process_id: "ConditionalStartCallerTest") }.must_raise ExecutionError
        _(error.message).must_match(/Called process ConditionalStartEventTest has no start event/)
      end

      it "should start processes whose start condition is true" do
        executions = context.start_with_conditions(variables: { start_me_up: true })
        _(executions.length).must_equal 1
        _(executions.first.child_by_step_id("Start").completed?).must_equal true
        _(executions.first.child_by_step_id("StartedTask").waiting?).must_equal true
      end

      it "should not start processes whose start condition is false" do
        _(context.start_with_conditions(variables: { start_me_up: false })).must_be_empty
        _(context.start_with_conditions).must_be_empty
      end

      it "should say when the given start event doesn't exist" do
        error = _ { context.start(process_id: "ConditionalStartCallerTest", start_event_id: "Typo") }.must_raise ExecutionError
        _(error.message).must_equal "Start event Typo not found in process ConditionalStartCallerTest."
      end

      describe :broken_condition do
        let(:definition) { context.process_by_id("ConditionalStartEventTest").start_events.first.conditional_event_definition }
        let(:condition_failures) { @events.select { |type, _| type == :condition_failed }.map(&:last) }

        before do
          @events = []
          @listener = BPMN.config.listener
          BPMN.config.listener = ->(args) { @events << args }
        end

        after { BPMN.config.listener = @listener }

        it "should not start and tell the listener when the condition fails to evaluate" do
          definition.condition = "=start_me_up ="
          _(context.start_with_conditions(variables: { start_me_up: true })).must_be_empty
          _(condition_failures.length).must_equal 1
          _(condition_failures.first[:start_event].id).must_equal "Start"
          _(condition_failures.first[:error]).must_be_kind_of DMN::SyntaxError
        end

        it "should not start and tell the listener when the condition is not FEEL" do
          definition.condition = "${ start_me_up }"
          _(context.start_with_conditions(variables: { start_me_up: true })).must_be_empty
          _(condition_failures.first[:error].message).must_match(/not a FEEL expression/)
        end
      end
    end

    describe :call_activity do
      let(:sources) { fixture_source("conditional_call_test.bpmn") }
      let(:execution) { @execution }
      let(:call) { execution.child_by_step_id("Call") }
      let(:variables) { { approved: true } }

      before { @execution = context.start(process_id: "ConditionalCallerTest", variables: variables) }

      it "should not see the caller's variables from inside the called process" do
        _(call.child_by_step_id("CalledCatch").waiting?).must_equal true
      end

      it "should see the call activity's variables from inside the called process" do
        call.variables["approved"] = true
        execution.check_conditions
        _(call.child_by_step_id("CalledCatch").completed?).must_equal true
      end

      describe :boundary do
        let(:variables) { { escalate: true } }

        it "should see the caller's variables from a boundary event on the call activity" do
          _(execution.children_by_step_id("CallBoundary").first.completed?).must_equal true
          _(execution.child_by_step_id("Escalated").waiting?).must_equal true
        end
      end
    end

    describe :scope do
      let(:sources) { fixture_source("conditional_scope_test.bpmn") }
      let(:execution) { @execution }
      let(:sub) { execution.child_by_step_id("Sub") }

      before { @execution = context.start }

      it "should see process variables from inside a subprocess" do
        execution.child_by_step_id("SetFlag").signal
        _(sub.child_by_step_id("SubCatch").completed?).must_equal true
        _(sub.child_by_step_id("SubTask").waiting?).must_equal true
      end

      it "should check conditions after output mappings without a signal result" do
        execution.child_by_step_id("SetFlag").signal
        _(execution.variables["approved"]).must_equal true
        _(sub.child_by_step_id("SubCatch").completed?).must_equal true
      end

      it "should see variables set inside the subprocess it is attached to" do
        execution.child_by_step_id("SetFlag").signal
        sub.child_by_step_id("SubTask").signal(escalate: true)
        _(execution.children_by_step_id("SubBoundary").first.completed?).must_equal true
        _(execution.child_by_step_id("Escalated").waiting?).must_equal true
      end

      it "should fire a non-interrupting boundary event each time its condition turns true" do
        execution.child_by_step_id("SetFlag").signal
        sub.child_by_step_id("SubTask").signal(escalate: true)
        _(execution.children_by_step_id("SubBoundary").map(&:status)).must_equal %w[completed waiting]
        _(execution.child_by_step_id("Escalated").waiting?).must_equal true

        # Still true: the re-armed boundary waits for the condition to turn false first.
        restored = BPMN.new(sources).restore(execution.serialize)
        restored_sub = restored.child_by_step_id("Sub")
        restored.check_conditions
        _(restored.children_by_step_id("SubBoundary").map(&:status)).must_equal %w[completed waiting]

        restored_sub.variables["escalate"] = false
        restored.check_conditions
        restored_sub.variables["escalate"] = true
        restored.check_conditions
        _(restored.children_by_step_id("SubBoundary").map(&:status)).must_equal %w[completed completed waiting]

        restored_sub.child_by_step_id("SubTask2").signal
        _(restored.children_by_step_id("SubBoundary").last.terminated?).must_equal true
      end

      describe :broken_condition do
        before do
          @events = []
          @listener = BPMN.config.listener
          BPMN.config.listener = ->(args) { @events << args }
          execution.child_by_step_id("CatchB").condition = "=b ="
        end

        after { BPMN.config.listener = @listener }

        it "should treat the condition as not met and tell the listener" do
          # SetFlag has output mappings, so what it is signaled with stays local.
          execution.variables["a"] = true
          execution.child_by_step_id("SetFlag").signal
          _(execution.child_by_step_id("CatchA").completed?).must_equal true
          _(sub.child_by_step_id("SubCatch").completed?).must_equal true
          _(execution.child_by_step_id("CatchB").waiting?).must_equal true

          failure = @events.find { |type, _| type == :condition_failed }
          _(failure[1][:execution].step.id).must_equal "CatchB"
          _(failure[1][:error]).must_be_kind_of DMN::SyntaxError
        end
      end

      describe :not_feel_condition do
        before do
          @events = []
          @listener = BPMN.config.listener
          BPMN.config.listener = ->(args) { @events << args }
          context.element_by_id("CatchB").conditional_event_definition.condition = "${ b }"
          @execution = context.start
        end

        after { BPMN.config.listener = @listener }

        it "should tell the listener once, when the event starts waiting" do
          # SetFlag has output mappings, so what it is signaled with stays local.
          execution.variables["a"] = true
          execution.child_by_step_id("SetFlag").signal
          _(execution.child_by_step_id("CatchB").waiting?).must_equal true

          failures = @events.select { |type, _| type == :condition_failed }.map(&:last)
          _(failures.length).must_equal 1
          _(failures.first[:execution].step.id).must_equal "CatchB"
          _(failures.first[:error].message).must_match(/"\$\{ b \}" is not a FEEL expression/)
        end
      end

      it "should continue events whose condition another conditional event made true" do
        # SetFlag has output mappings, so what it is signaled with stays local.
        execution.variables["a"] = true
        execution.child_by_step_id("SetFlag").signal
        _(execution.child_by_step_id("CatchA").completed?).must_equal true
        _(execution.child_by_step_id("CatchB").completed?).must_equal true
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
        _(error_event.error_event_definition).wont_be_nil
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
          _(execution).must_be :completed?
          _(service_task.terminated?).must_equal true
          _(end_event).must_be_nil
          _(end_failed_event).must_be :completed?
        end
      end

      # Zeebe's job workers throw a BPMN error by its errorCode.
      describe "by its errorCode" do
        before { service_task.throw_error("unavailable") }

        it "should catch it as Zeebe does" do
          _(execution).must_be :completed?
          _(end_failed_event).must_be :completed?
        end
      end
    end

    # A service throws a BPMN error as a Zeebe job worker's throw error
    # command does: no retries, the variables to the catch event.
    describe "from a service" do
      before do
        @calls = 0
        @code = code
        service = lambda do |_variables, _headers|
          @calls += 1
          raise ServiceError.new(@code, "Fully booked", variables: { reason: "full" }) if @code

          { "booked" => true }
        end
        @execution = BPMN.new(sources, services: { "book_reservation" => service }).start
        @execution.run_automated_tasks
      end

      let(:code) { "unavailable" }
      let(:execution) { @execution }
      let(:service_task) { execution.child_by_step_id("ServiceTask") }

      describe "that a boundary event catches" do
        it "should end the task and take the error's path, without retrying" do
          _(@calls).must_equal 1
          _(service_task).must_be :terminated?
          _(execution.child_by_step_id("EndFailed")).must_be :completed?
          _(execution).must_be :completed?
        end

        it "should give the catch event the error's variables" do
          _(execution.child_by_step_id("Error").variables["reason"]).must_equal "full"
        end
      end

      describe "that nothing catches" do
        let(:code) { "overbooked" }

        it "should raise an incident with the code and message, without retrying" do
          _(@calls).must_equal 1
          _(service_task).must_be :waiting?
          _(service_task.incident).must_equal({
            "message"       => 'Error "overbooked" (Fully booked) was thrown, but nothing catches it.',
            "error_name"    => "overbooked",
            "error_message" => "Fully booked",
          })
        end

        it "should run the service again when the incident is resolved" do
          @code = nil
          service_task.resolve_incident
          _(@calls).must_equal 2
          _(execution.child_by_step_id("End")).must_be :completed?
          _(execution.variables["booked"]).must_equal true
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
        _(start_event.message_event_definitions).wont_be_empty
        _(catch_event.message_event_definitions).wont_be_empty
        _(boundary_event.message_event_definitions).wont_be_empty
        _(throw_event.message_event_definitions).wont_be_empty
        _(end_event.message_event_definitions).wont_be_empty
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
            _(catch_event).must_be :completed?
            _(execution.variables["hello"]).must_equal "world"
            _(host_task.waiting?).must_equal true
          end

          describe :boundary do
            before { execution.throw_message("Message_Boundary", variables: { "foo": "bar" }) }

            it "should terminate the host step" do
              _(boundary_event).must_be :completed?
              _(execution.variables["foo"]).must_equal "bar"
              _(host_task.terminated?).must_equal true
              _(end_event).must_be :completed?
            end
          end

          describe :throw do
            before { host_task.signal }

            it "should throw a message" do
              _(execution).must_be :completed?
              _(host_task).must_be :completed?
              _(boundary_event.terminated?).must_equal true
              _(end_event).must_be :completed?
            end
          end
        end

        describe :no_matches do
          let(:message_name) { "Message_NoMatch" }

          it "should not start any executions" do
            _(executions).must_be_empty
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
        _(catch_event.signal?).must_equal true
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
            _(boundary_event).must_be :completed?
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

        it "should trigger the catch event in the subprocess and wait for it" do
          _(sub_catch.completed?).must_equal true
          _(sub_process.child_by_step_id("SubTask").waiting?).must_equal true
          _(execution.ended?).must_equal false
        end

        describe "and the subprocess finishes" do
          before { sub_process.child_by_step_id("SubTask").signal }

          it "should end the process" do
            _(sub_process.completed?).must_equal true
            _(execution.completed?).must_equal true
          end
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
        _(escalation_event.escalation_event_definition).wont_be_nil
        _(non_interrupting_event.escalation_event_definition).wont_be_nil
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
          _(execution).must_be :completed?
          _(service_task.terminated?).must_equal true
          _(end_event).must_be_nil
          _(end_escalated_event).must_be :completed?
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
          _(execution).must_be :completed?
          _(service_task).must_be :completed?
          _(end_event).must_be :completed?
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

        it "should end the path but keep the other branch running" do
          _(execution.ended?).must_equal false
          _(task_a).must_be :completed?
          _(end_none_event.completed?).must_equal true
          _(task_b.waiting?).must_equal true
        end

        describe "and then the other branch ends" do
          before { task_b.signal }

          it "should end the process" do
            _(execution).must_be :completed?
            _(task_b.completed?).must_equal true
            _(end_terminated_event).must_be :completed?
          end
        end
      end

      describe :terminate_path do
        before { task_b.signal }

        it "should complete the process normally" do
          _(execution).must_be :completed?
          _(task_a.terminated?).must_equal true
          _(task_b).must_be :completed?
          _(end_none_event).must_be_nil
          _(end_terminated_event).must_be :completed?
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
          _(execution).must_be :completed?
          _(catch_event).must_be :completed?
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
          _(host_task.attachments).wont_be_empty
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
            _(execution).must_be :completed?
            _(host_task.terminated?).must_equal true
            _(interrupting_event).must_be :completed?
          end
        end
      end
    end
  end
end
