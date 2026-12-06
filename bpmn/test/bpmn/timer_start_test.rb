# frozen_string_literal: true

require "test_helper"

module BPMN
  # Timer start events, for an external scheduler: the context schedules
  # them as Zeebe does on deployment, says when one next fires, and starts
  # the processes whose timers are due. The schedule is in its state.
  describe "timer start events" do
    def process(id, timer)
      <<~XML
        <bpmn:process id="#{id}" isExecutable="true">
          <bpmn:startEvent id="#{id}Start">
            <bpmn:outgoing>#{id}Flow</bpmn:outgoing>
            <bpmn:timerEventDefinition>#{timer}</bpmn:timerEventDefinition>
          </bpmn:startEvent>
          <bpmn:sequenceFlow id="#{id}Flow" sourceRef="#{id}Start" targetRef="#{id}Task" />
          <bpmn:userTask id="#{id}Task"><bpmn:incoming>#{id}Flow</bpmn:incoming></bpmn:userTask>
        </bpmn:process>
      XML
    end

    def definitions(*processes)
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          #{processes.join}
        </bpmn:definitions>
      XML
    end

    let(:daily) { process("Daily", "<bpmn:timeCycle>R/2030-01-01T09:00:00Z/P1D</bpmn:timeCycle>") }
    let(:once) { process("Once", "<bpmn:timeDate>2030-01-02T00:00:00Z</bpmn:timeDate>") }
    let(:soon) { process("Soon", "<bpmn:timeDuration>PT1H</bpmn:timeDuration>") }
    let(:twice) { process("Twice", "<bpmn:timeCycle>R2/PT10M</bpmn:timeCycle>") }
    let(:sources) { definitions(daily, once, soon, twice) }
    let(:deployed_at) { Time.utc(2029, 12, 31) }
    let(:context) { travel_to(deployed_at) { BPMN.new(sources).tap(&:next_timer_start_at) } }

    def started(at, context = self.context)
      travel_to(at) { context.start_with_timers.map { |execution| execution.step.id } }
    end

    it "should schedule each on deployment, and say when the next one fires" do
      _(context.next_timer_start_at).must_equal deployed_at + 10.minutes
      started(deployed_at + 15.minutes)
      _(context.next_timer_start_at).must_equal deployed_at + 20.minutes
      started(deployed_at + 25.minutes)
      _(context.next_timer_start_at).must_equal deployed_at + 1.hour
    end

    it "should start the processes whose timers are due" do
      _(started(deployed_at + 5.minutes)).must_equal []
      _(started(deployed_at + 15.minutes)).must_equal ["Twice"]
      _(started(deployed_at + 25.minutes)).must_equal ["Twice"]
      _(started(deployed_at + 2.hours)).must_equal ["Soon"]
      _(started(deployed_at + 3.hours)).must_equal []
    end

    it "should leave a started process past its start event" do
      context
      execution = travel_to(deployed_at + 15.minutes) { context.start_with_timers.first }
      _(execution.child_by_step_id("TwiceTask")).must_be :waiting?
      _(context.executions).must_include execution
    end

    # Camunda: a start in the past "fires immediately upon deployment, and
    # then continues with the regular interval from that point on".
    it "should start a process once for a timer that is late, then go on from then" do
      _(started(Time.utc(2030, 1, 3, 12)).sort).must_equal %w[Daily Once Soon Twice]
      _(context.next_timer_start_at).must_equal Time.utc(2030, 1, 3, 12, 10) # Twice's second
      _(started(Time.utc(2030, 1, 3, 12, 10))).must_equal ["Twice"]
      _(context.next_timer_start_at).must_equal Time.utc(2030, 1, 4, 12) # Daily, a day after it fired
    end

    it "should fire a past date at once" do
      late = travel_to(Time.utc(2030, 6, 1)) { BPMN.new(definitions(once)) }
      _(started(Time.utc(2030, 6, 1), late)).must_equal ["Once"]
      _(late.next_timer_start_at).must_be_nil
    end

    it "should keep the schedule in the context's state" do
      started(deployed_at + 15.minutes)
      state = context.serialize_state
      restored = travel_to(deployed_at + 1.day) { BPMN.new(sources).restore_state(state) }
      _(restored.next_timer_start_at).must_equal deployed_at + 20.minutes
      _(started(deployed_at + 1.day, restored).sort).must_equal %w[Soon Twice]
      _(started(deployed_at + 1.day + 1.hour, restored)).must_equal []
    end

    it "should schedule a timer anew when it changes, and drop one no longer there" do
      state = context.serialize_state
      changed = definitions(daily, once, soon, process("Twice", "<bpmn:timeCycle>R2/PT30M</bpmn:timeCycle>"))
      redeployed = travel_to(deployed_at + 1.hour) { BPMN.new(changed).restore_state(state).tap(&:next_timer_start_at) }
      _(JSON.parse(redeployed.serialize_state)["timers"].dig("Twice/TwiceStart", "due_at")).must_equal (deployed_at + 90.minutes).iso8601(6)
      smaller = travel_to(deployed_at + 1.hour) { BPMN.new(definitions(daily)).restore_state(state) }
      _(JSON.parse(smaller.serialize_state)["timers"].keys).must_equal ["Daily/DailyStart"]
    end

    it "should count monthly cycles by the calendar" do
      monthly = travel_to(deployed_at) { BPMN.new(definitions(process("Monthly", "<bpmn:timeCycle>R/2030-01-31T00:00:00Z/P1M</bpmn:timeCycle>"))) }
      _(started(Time.utc(2030, 1, 31), monthly)).must_equal ["Monthly"]
      _(monthly.next_timer_start_at).must_equal Time.utc(2030, 2, 28)
    end

    it "should give the scheduler one time and one call for every timer" do
      context
      execution = travel_to(deployed_at) { Execution.start(context: context, process: context.process_by_id("Twice"), start_event_id: "TwiceStart") }
      _(context.next_timer_at).must_equal deployed_at + 10.minutes
      _(travel_to(deployed_at + 10.minutes) { context.check_timers }.map { |started| started.step.id }).must_equal ["Twice"]
      _(execution.child_by_step_id("TwiceTask")).must_be :waiting?
    end
  end
end
