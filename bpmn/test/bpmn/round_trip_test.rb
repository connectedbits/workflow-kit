# frozen_string_literal: true

require "test_helper"

module BPMN
  # Saved states as an app keeps them: parsed into a record's JSON
  # attribute, restored, changed and saved again, maybe many times.
  describe "saving and restoring" do
    let(:hello_world) { [fixture_source("hello_world.bpmn"), fixture_source("choose_greeting.dmn")] }

    it "should leave a parsed state it restores from unchanged" do
      state = JSON.parse(BPMN.new(hello_world).start.serialize)
      before = Marshal.load(Marshal.dump(state))

      execution = BPMN.restore(hello_world, execution_state: state)
      execution.child_by_step_id("IntroduceYourself").signal(name: "Eric", language: "it", formal: false, cookie: true)

      _(state).must_equal before
      _(BPMN.restore(hello_world, execution_state: state).child_by_step_id("IntroduceYourself").waiting?).must_equal true
    end

    [
      ["hello_world.bpmn", "choose_greeting.dmn"],
      ["timer_event_definition_test.bpmn"],
      ["parallel_gateway_test.bpmn"],
      ["boundary_event_test.bpmn"],
      ["intermediate_catch_event_test.bpmn"],
    ].each do |files|
      it "should restore #{files.first} to the same state, from text or parsed" do
        sources = files.map { |file| fixture_source(file) }
        state = BPMN.new(sources).start(variables: { "n" => 1, "s" => "a", "list" => [1, { "k" => true }] }).serialize

        _(BPMN.restore(sources, execution_state: state).serialize).must_equal state
        _(BPMN.restore(sources, execution_state: JSON.parse(state)).serialize).must_equal state
      end
    end

    # travel_to drops fractions of a second, so these start on a whole one.
    describe "a timer" do
      let(:sources) { fixture_source("timer_event_definition_test.bpmn") }

      it "should fire at the time it said it would, as a scheduler wakes it" do
        execution = travel_to(Time.utc(2030, 1, 1, 9)) { BPMN.new(sources).start }
        due = execution.next_timer_expires_at

        travel_to(due - 1) { execution.check_expired_timers }
        _(execution.child_by_step_id("Catch").waiting?).must_equal true

        travel_to(due) { execution.check_expired_timers }
        _(execution.child_by_step_id("Catch").completed?).must_equal true
      end

      it "should fire at the time it said it would after a restore" do
        state = travel_to(Time.utc(2030, 1, 1, 9)) { BPMN.new(sources).start.serialize }
        execution = BPMN.restore(sources, execution_state: state)

        travel_to(execution.next_timer_expires_at) do
          execution = BPMN.restore(sources, execution_state: state)
          execution.check_expired_timers
        end
        _(execution.child_by_step_id("Catch").completed?).must_equal true
      end
    end
  end
end
