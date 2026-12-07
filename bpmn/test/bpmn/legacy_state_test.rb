# frozen_string_literal: true

require "test_helper"

module BPMN
  # Instances saved by the released 0.5.0 (test/fixtures/legacy, made by
  # generate_v0_5_0.rb from 0.5.0's own code) must restore and run to their
  # end, as their models were written to.
  describe "states saved by 0.5.0" do
    let(:legacy_dir) { File.expand_path("../fixtures/legacy/v0_5_0", __dir__) }

    def legacy(name)
      sources = JSON.parse(File.read(File.join(legacy_dir, "index.json"))).fetch(name).fetch("sources")
      BPMN.restore(sources.map { |file| File.read(File.join(legacy_dir, file)) },
                   execution_state: File.read(File.join(legacy_dir, "#{name}.json")),
                   services:        { "ChooseFortuneService" => ->(_, _) { "fortune" } })
    end

    def settle(execution)
      loop do
        runnable = execution.waiting_automated_tasks.reject(&:incident?)
        execution.run_automated_tasks
        break if execution.waiting_automated_tasks.reject(&:incident?) == runnable
      end
    end

    it "should restore every one, and save it again as the current version, keeping its legacy rules" do
      JSON.parse(File.read(File.join(legacy_dir, "index.json"))).each_key do |name|
        execution = legacy(name)
        saved = JSON.parse(execution.serialize)
        _(saved["version"]).must_equal Migrations::VERSION, name
        _(saved["legacy"]).must_equal ["decision_outputs"], name
        _(JSON.parse(BPMN.restore(execution.context.sources, execution_state: execution.serialize).serialize)).must_equal saved, name
      end
    end

    it "should give variables back as 0.5.0 did, which saved them untyped" do
      variables = legacy("hello_world_waiting").variables
      _(variables.slice("price", "wait", "grace", "due_on", "count", "formal", "nothing")).must_equal(
        { "price" => "19.99", "wait" => 7200, "grace" => 2_629_746, "due_on" => "2026-04-01", "count" => 3, "formal" => false, "nothing" => nil },
      )
      _(variables["customer"]).must_equal({ "id" => 42, "tags" => %w[vip net-30], "address" => { "city" => "Rome" } })
    end

    it "should keep 0.5.0's decision shape for an instance started then, so its model reads it" do
      execution = legacy("hello_world_waiting")
      execution.child_by_step_id("IntroduceYourself").signal(name: "Eric", language: "it", formal: false, cookie: true)
      settle(execution) # runs the decision, the service and the script
      _(execution).must_be :completed?
      _(execution.variables["choose_greeting"]).must_equal({ "greeting" => "Ciao" })
      _(execution.variables["message"]).must_equal "👋 Ciao Eric 🥠 fortune"
    end

    it "should finish one saved after its decision" do
      execution = legacy("hello_world_decided")
      settle(execution)
      _(execution).must_be :completed?
      _(execution.variables["message"]).must_include "👋 Ciao Eric 🥠 "
    end

    it "should fire the timers it was waiting on" do
      %w[timer_waiting event_based_waiting].each do |name|
        execution = legacy(name)
        travel_to(execution.next_timer_expires_at + 1) { execution.check_expired_timers }
        _(execution.completed?).must_equal true, name
      end
      execution = legacy("hello_world_waiting")
      _(execution.child_by_step_id("EggTimer").timer_expires_at).must_equal Time.utc(2026, 3, 7, 16, 30, 15)
    end

    it "should go on at its waiting tasks, messages and errors" do
      execution = legacy("parallel_waiting")
      %w[TaskA TaskB].each { |id| execution.child_by_step_id(id).signal }
      _(execution).must_be :completed?

      execution = legacy("sub_process_waiting")
      execution.waiting_tasks.each(&:signal)
      _(execution).must_be :completed?

      execution = legacy("boundary_waiting")
      execution.child_by_step_id("HostTask").signal
      _(execution).must_be :completed?

      execution = legacy("message_waiting")
      execution.throw_message(nil)
      _(execution).must_be :completed?

      execution = legacy("error_boundary_waiting")
      execution.child_by_step_id("ServiceTask").throw_error("Error_Unavailable") # 0.5.0 threw by name
      _(execution).must_be :completed?
    end

    describe "a message catcher saved waiting, without the correlation key 0.5.0 didn't check" do
      let(:keyed) do
        File.read(File.join(legacy_dir, "intermediate_catch_event_test.bpmn"))
          .sub('<bpmn:messageEventDefinition id="MessageEventDefinition_0tbqw3z" />', '<bpmn:messageEventDefinition id="MessageEventDefinition_0tbqw3z" messageRef="Paid" />')
          .sub("</bpmn:process>", '</bpmn:process><bpmn:message id="Paid" name="Paid"><bpmn:extensionElements><zeebe:subscription correlationKey="=order_id" /></bpmn:extensionElements></bpmn:message>')
      end

      def restore(model, key_expression: nil)
        state = JSON.parse(File.read(File.join(legacy_dir, "message_waiting.json")))
        state["children"].each { |child| child["message_names"] = ["Paid"] if child["step_id"] == "Catch" }
        BPMN.restore([key_expression ? model.sub("=order_id", key_expression) : model], execution_state: state)
      end

      it "should get its key when restored, so a message with the key reaches it" do
        execution = restore(keyed)
        _(execution.child_by_step_id("Catch").correlation_key).must_equal "7"
        _(execution.throw_message("Paid")).must_be_nil
        _(execution.throw_message("Paid", correlation_key: 8)).must_be_nil
        _(execution.throw_message("Paid", correlation_key: 7)).wont_be_nil
        _(execution).must_be :completed?
      end

      it "should keep it once saved again" do
        saved = restore(keyed).serialize
        _(BPMN.restore([keyed], execution_state: saved).child_by_step_id("Catch").correlation_key).must_equal "7"
      end

      it "should be left without one when its key can't be evaluated, for a message without a key" do
        execution = restore(keyed, key_expression: "=missing.id")
        _(execution.child_by_step_id("Catch").correlation_key).must_be_nil
        _(execution.throw_message("Paid")).wont_be_nil
      end

      it "should be left without one when evaluating its key raises, as in strict mode" do
        FEEL.config.strict = true
        _(restore(keyed, key_expression: "=missing").child_by_step_id("Catch").correlation_key).must_be_nil
      ensure
        FEEL.config.strict = false
      end
    end

    it "should start new instances under today's rules" do
      sources = [fixture_source("hello_world.bpmn"), fixture_source("choose_greeting.dmn")]
      execution = BPMN.new(sources).start
      saved = JSON.parse(execution.serialize)
      _(saved["version"]).must_equal Migrations::VERSION
      _(saved).wont_include "legacy"
      _(execution.legacy?("decision_outputs")).must_equal false
    end

    it "should refuse a state from a newer engine" do
      state = JSON.parse(File.read(File.join(legacy_dir, "timer_waiting.json"))).merge("version" => Migrations::VERSION + 1)
      sources = [File.read(File.join(legacy_dir, "timer_event_definition_test.bpmn"))]
      error = _ { BPMN.restore(sources, execution_state: state) }.must_raise ExecutionError
      _(error.message).must_include "upgrade the bpmn gem"

      _ { BPMN.new(sources).restore_state({ "version" => 2 }) }.must_raise ExecutionError
    end
  end
end
