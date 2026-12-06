# frozen_string_literal: true

require "test_helper"

module BPMN
  # Timer cycles (ISO 8601 repeating intervals, as in Zeebe) on timers that
  # can fire more than once: non-interrupting boundary events and event
  # subprocesses.
  describe "timer cycles" do
    def sources(cycle, esp_cycle: "R/PT1H")
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Cycles" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToWork</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToWork" sourceRef="Start" targetRef="Work" />
            <bpmn:userTask id="Work"><bpmn:incoming>ToWork</bpmn:incoming></bpmn:userTask>
            <bpmn:boundaryEvent id="Nag" attachedToRef="Work" cancelActivity="false">
              <bpmn:outgoing>ToNagged</bpmn:outgoing>
              <bpmn:timerEventDefinition id="NagTimer"><bpmn:timeCycle>#{cycle}</bpmn:timeCycle></bpmn:timerEventDefinition>
            </bpmn:boundaryEvent>
            <bpmn:sequenceFlow id="ToNagged" sourceRef="Nag" targetRef="Nagged" />
            <bpmn:endEvent id="Nagged"><bpmn:incoming>ToNagged</bpmn:incoming></bpmn:endEvent>
            <bpmn:subProcess id="Hourly" triggeredByEvent="true">
              <bpmn:startEvent id="HourlyStart" isInterrupting="false">
                <bpmn:outgoing>ToTick</bpmn:outgoing>
                <bpmn:timerEventDefinition id="HourlyTimer"><bpmn:timeCycle>#{esp_cycle}</bpmn:timeCycle></bpmn:timerEventDefinition>
              </bpmn:startEvent>
              <bpmn:sequenceFlow id="ToTick" sourceRef="HourlyStart" targetRef="Tick" />
              <bpmn:endEvent id="Tick"><bpmn:incoming>ToTick</bpmn:incoming></bpmn:endEvent>
            </bpmn:subProcess>
          </bpmn:process>
        </bpmn:definitions>
      XML
    end

    def fired(execution, id)
      execution.children_by_step_id(id).count(&:completed?)
    end

    let(:started) { Time.utc(2026, 1, 1, 12) }

    def start(xml)
      travel_to(started) { BPMN.new(xml).start }
    end

    def check(execution, at)
      travel_to(at) { execution.check_expired_timers }
    end

    it "should fire a boundary timer the number of times its cycle says, an interval apart" do
      execution = start(sources("R3/PT10M"))
      _(execution.child_by_step_id("Nag").timer_expires_at).must_equal started + 10.minutes
      5.times { |n| check(execution, started + (10 * (n + 1)).minutes + 1.second) }
      _(fired(execution, "Nag")).must_equal 3
      _(execution.children_by_step_id("Nag").count(&:waiting?)).must_equal 0
      _(execution.child_by_step_id("Work")).must_be :waiting?
    end

    it "should repeat without end with no count, while the scope is active" do
      execution = start(sources("R1/PT1M"))
      4.times { |n| check(execution, started + (n + 1).hours + 1.second) }
      _(fired(execution, "HourlyStart")).must_equal 4
      _(execution.children_by_step_id("HourlyStart").count(&:waiting?)).must_equal 1
    end

    it "should keep counting through serialization" do
      execution = start(sources("R2/PT10M"))
      check(execution, started + 11.minutes)
      restored = BPMN.new(sources("R2/PT10M")).restore(execution.serialize)
      2.times { |n| check(restored, started + (21 + 10 * n).minutes) }
      _(fired(restored, "Nag")).must_equal 2
    end

    # Camunda: a cycle started in the past "fires immediately ... and then
    # continues with the regular interval from that point on".
    it "should fire once when late, then go on an interval from then" do
      execution = start(sources("R/PT10M"))
      check(execution, started + 35.minutes)
      _(fired(execution, "Nag")).must_equal 1
      _(execution.children_by_step_id("Nag").find(&:waiting?).timer_expires_at).must_equal started + 45.minutes
      check(execution, started + 46.minutes)
      _(fired(execution, "Nag")).must_equal 2
      _(execution.children_by_step_id("Nag").find(&:waiting?).timer_expires_at).must_equal started + 55.minutes
    end

    it "should start a cycle at its start time" do
      execution = BPMN.new(sources("R2/2030-01-02T03:00:00Z/PT1H")).start
      _(execution.child_by_step_id("Nag").timer_expires_at).must_equal Time.utc(2030, 1, 2, 3)
    end

    # As in Zeebe, a zone id after the offset; a time without either is in
    # the context's time zone. Days added keep the zone's wall clock.
    it "should read a start time's zone" do
      berlin = BPMN.new(sources("R/2030-03-30T10:00:00+01:00[Europe/Berlin]/P1D")).start
      _(berlin.child_by_step_id("Nag").timer_expires_at).must_equal Time.utc(2030, 3, 30, 9)
      check(berlin, Time.utc(2030, 3, 30, 9, 0, 1))
      _(berlin.children_by_step_id("Nag").find(&:waiting?).timer_expires_at).must_equal Time.utc(2030, 3, 31, 8) # summer time
      local = BPMN.new(sources("R/2030-01-02T03:00:00/PT1H"), time_zone: "Asia/Tokyo").start
      _(local.child_by_step_id("Nag").timer_expires_at).must_equal Time.utc(2030, 1, 1, 18)
    end

    it "should refuse a cycle it can't read, when it loads" do
      _(-> { BPMN.new(sources("0 0 * * *")) }).must_raise InvalidDefinitions
      error = _(-> { BPMN.new(sources("0 0 25 * * *")) }).must_raise InvalidDefinitions
      _(error.message).must_include 'its timer cycle "0 0 25 * * *" can\'t be read'
    end

    # Zeebe takes Spring's cron expressions, with seconds, in a timer cycle.
    describe "a cron expression" do
      it "should fire at each time it names, without end" do
        execution = start(sources("0 0 9 * * MON-FRI")) # 2026-01-01 12:00 is a Thursday
        _(execution.child_by_step_id("Nag").timer_expires_at).must_equal Time.utc(2026, 1, 2, 9)
        check(execution, Time.utc(2026, 1, 2, 9, 0, 1))
        _(execution.children_by_step_id("Nag").find(&:waiting?).timer_expires_at).must_equal Time.utc(2026, 1, 5, 9)
        check(execution, Time.utc(2026, 1, 5, 9, 0, 1))
        _(fired(execution, "Nag")).must_equal 2
      end

      it "should run on the context's time zone, or the one it names" do
        execution = travel_to(started) { BPMN.new(sources("0 0 9 * * *"), time_zone: "America/New_York").start }
        _(execution.child_by_step_id("Nag").timer_expires_at).must_equal Time.utc(2026, 1, 1, 14)
        execution = start(sources("CRON_TZ=Asia/Tokyo 0 0 9 * * *"))
        _(execution.child_by_step_id("Nag").timer_expires_at).must_equal Time.utc(2026, 1, 2, 0)
      end

      it "should fire once when late, then at its next time after" do
        execution = start(sources("0 0 * * * *"))
        check(execution, started + 5.hours + 30.minutes)
        _(fired(execution, "Nag")).must_equal 1
        _(execution.children_by_step_id("Nag").find(&:waiting?).timer_expires_at).must_equal started + 6.hours
      end

      it "should keep its place through serialization" do
        execution = start(sources("0 */30 * * * *"))
        check(execution, started + 31.minutes)
        restored = BPMN.new(sources("0 */30 * * * *")).restore(execution.serialize)
        _(restored.children_by_step_id("Nag").find(&:waiting?).timer_expires_at).must_equal started + 60.minutes
      end

      it "should start a process on a timer start event" do
        xml = sources("R/PT1H").sub(%(<bpmn:startEvent id="Start">), %(<bpmn:startEvent id="Start"><bpmn:timerEventDefinition><bpmn:timeCycle>0 0 6 L * ?</bpmn:timeCycle></bpmn:timerEventDefinition>))
        _(travel_to(started) { BPMN.new(xml).next_timer_start_at }).must_equal Time.utc(2026, 1, 31, 6)
      end
    end
  end
end
