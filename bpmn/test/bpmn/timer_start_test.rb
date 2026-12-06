# frozen_string_literal: true

require "test_helper"

module BPMN
  # Timer start events, for an external scheduler: the context says when
  # one next fires, and starts the processes whose timers fired since the
  # scheduler last called.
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

    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          #{process("Daily", "<bpmn:timeCycle>R/2030-01-01T09:00:00Z/P1D</bpmn:timeCycle>")}
          #{process("Once", "<bpmn:timeDate>2030-01-02T00:00:00Z</bpmn:timeDate>")}
          #{process("Soon", "<bpmn:timeDuration>PT1H</bpmn:timeDuration>")}
          #{process("Twice", "<bpmn:timeCycle>R2/PT10M</bpmn:timeCycle>")}
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }
    let(:deployed_at) { Time.utc(2029, 12, 31) }

    def started(after, now)
      context.start_with_timers(after: after, now: now, deployed_at: deployed_at).map { |execution| execution.step.id }
    end

    it "should say when the next one fires" do
      _(context.next_timer_start_at(after: deployed_at, deployed_at: deployed_at)).must_equal deployed_at + 10.minutes
      _(context.next_timer_start_at(after: deployed_at + 20.minutes, deployed_at: deployed_at)).must_equal deployed_at + 1.hour
      _(context.next_timer_start_at(after: Time.utc(2030, 1, 1, 9), deployed_at: deployed_at)).must_equal Time.utc(2030, 1, 2)
      _(context.next_timer_start_at(after: Time.utc(2030, 1, 2), deployed_at: deployed_at)).must_equal Time.utc(2030, 1, 2, 9)
    end

    it "should start the processes whose timers fired since the last call" do
      _(started(deployed_at, deployed_at + 5.minutes)).must_equal []
      _(started(deployed_at + 5.minutes, deployed_at + 15.minutes)).must_equal ["Twice"]
      _(started(deployed_at + 15.minutes, deployed_at + 25.minutes)).must_equal ["Twice"]
      _(started(deployed_at + 25.minutes, deployed_at + 2.hours)).must_equal ["Soon"]
    end

    it "should leave a started process past its start event" do
      execution = context.start_with_timers(after: deployed_at, now: deployed_at + 15.minutes, deployed_at: deployed_at).first
      _(execution.child_by_step_id("TwiceTask")).must_be :waiting?
      _(context.executions).must_include execution
    end

    it "should start a process once for a timer that fired more than once" do
      _(started(Time.utc(2030, 1, 1, 8), Time.utc(2030, 1, 3, 12)).sort).must_equal %w[Daily Once]
    end

    it "should need deployed_at only for a duration or a cycle without a start" do
      _ { context.next_timer_start_at(after: deployed_at) }.must_raise ArgumentError
      only_dates = BPMN.new(sources.gsub(/#{Regexp.escape(process("Soon", "<bpmn:timeDuration>PT1H</bpmn:timeDuration>"))}|#{Regexp.escape(process("Twice", "<bpmn:timeCycle>R2/PT10M</bpmn:timeCycle>"))}/, ""))
      _(only_dates.next_timer_start_at(after: Time.utc(2030, 1, 1))).must_equal Time.utc(2030, 1, 1, 9)
    end

    it "should count monthly cycles by the calendar" do
      monthly = BPMN.new(sources.sub("R/2030-01-01T09:00:00Z/P1D", "R/2030-01-31T00:00:00Z/P1M"))
      _(monthly.next_timer_start_at(after: Time.utc(2030, 3, 1), deployed_at: deployed_at)).must_equal Time.utc(2030, 3, 31)
    end
  end
end
