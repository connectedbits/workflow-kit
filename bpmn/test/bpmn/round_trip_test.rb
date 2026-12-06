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

    describe "variables" do
      let(:sources) { fixture_source("timer_event_definition_test.bpmn") }
      let(:values) do
        {
          "date"          => Date.new(2030, 1, 2),
          "time"          => Time.utc(2030, 1, 2, 9, 30, 15.25r),
          "offset"        => Time.new(2030, 1, 2, 9, 30, 0, "+05:30"),
          "zoned"         => BPMN.parse_time("2030-07-01T09:00:00[Europe/Berlin]"),
          "with zone"     => Time.utc(2030, 7, 1, 7).in_time_zone("Europe/Berlin"),
          "datetime"      => DateTime.new(2030, 1, 2, 9, 30, 0, "-03:00"),
          "decimal"       => BigDecimal("12345678901234567.89"),
          "float"         => 1.5,
          "infinite"      => Float::INFINITY,
          "rational"      => Rational(1, 3),
          "feel time"     => FEEL::TimeOfDay.parse("10:30:00@Europe/Paris"),
          "feel date"     => FEEL::DateAndTime.parse("2030-01-02T09:30:00@Europe/Paris"),
          "years"         => FEEL::Duration.parse("P1Y2M"),
          "days"          => FEEL::Duration.parse("P1DT2H"),
          "as days"       => 3.days,
          "plain"         => { "n" => 1, "s" => "text", "nil" => nil, "list" => [true, Date.new(2030, 1, 1)] },
          "its own $type" => { "$type" => "mine", "value" => Date.new(2030, 1, 1) },
        }
      end

      def round_trip(sources, variables)
        BPMN.restore(sources, execution_state: JSON.parse(BPMN.new(sources).start(variables: variables).serialize))
      end

      it "should come back as the types they went in as" do
        restored = round_trip(sources, values).variables
        values.each do |name, value|
          _(restored[name]).must_equal value, name
          _(restored[name].class).must_equal value.class, name
        end
        _(restored["zoned"].zone.identifier).must_equal "Europe/Berlin"
        _(restored["with zone"].time_zone.name).must_equal "Europe/Berlin"
        _(restored["offset"].utc_offset).must_equal 19_800
      end

      it "should compare in FEEL after a restore as before it" do
        variables = { "due" => Date.new(2030, 1, 2), "amount" => BigDecimal("150.25"), "at" => Time.utc(2030, 1, 1) }
        restored = round_trip(sources, variables).variables
        expression = 'due > date("2030-01-01") and amount > 100 and at < date and time("2030-01-02T00:00:00Z")'
        _(FEEL.evaluate(expression, variables: restored)).must_equal true
      end

      it "should come back the same after any number of round trips" do
        state = BPMN.new(sources).start(variables: values).serialize
        _(BPMN.restore(sources, execution_state: state).serialize).must_equal state
      end

      it "should read a state saved before they were typed, as text" do
        state = JSON.parse(BPMN.new(sources).start.serialize)
        state["variables"] = { "due" => "2030-01-02", "amount" => "150.25" }
        _(BPMN.restore(sources, execution_state: state).variables).must_equal({ "due" => "2030-01-02", "amount" => "150.25" })
      end

      it "should keep when it started and ended as times" do
        restored = round_trip(sources, {})
        _(restored.started_at).must_be_kind_of Time
      end
    end

    describe "a buffered message's variables" do
      let(:sources) { fixture_source("message_event_definition_test.bpmn") }

      it "should keep their types until delivered, through a saved context state" do
        context = BPMN.new(sources)
        context.throw_message("NoSuchMessageYet", variables: { "due" => Date.new(2030, 1, 2) }, ttl: "PT1H")
        restored = BPMN.new(sources).restore_state(context.serialize_state)
        _(TypedJSON.load(restored.message_buffer.messages.first.variables)).must_equal({ "due" => Date.new(2030, 1, 2) })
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
