# frozen_string_literal: true

require "test_helper"

module BPMN
  describe "timers" do
    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Timers" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToFork</bpmn:outgoing></bpmn:startEvent>
            <bpmn:sequenceFlow id="ToFork" sourceRef="Start" targetRef="Fork" />
            <bpmn:parallelGateway id="Fork">
              <bpmn:incoming>ToFork</bpmn:incoming>
              <bpmn:outgoing>ToAt</bpmn:outgoing>
              <bpmn:outgoing>ToAtExpression</bpmn:outgoing>
              <bpmn:outgoing>ToAfterExpression</bpmn:outgoing>
            </bpmn:parallelGateway>
            <bpmn:sequenceFlow id="ToAt" sourceRef="Fork" targetRef="At" />
            <bpmn:intermediateCatchEvent id="At">
              <bpmn:incoming>ToAt</bpmn:incoming>
              <bpmn:timerEventDefinition id="AtTimer"><bpmn:timeDate>2030-01-02T03:04:05Z</bpmn:timeDate></bpmn:timerEventDefinition>
            </bpmn:intermediateCatchEvent>
            <bpmn:sequenceFlow id="ToAtExpression" sourceRef="Fork" targetRef="AtExpression" />
            <bpmn:intermediateCatchEvent id="AtExpression">
              <bpmn:incoming>ToAtExpression</bpmn:incoming>
              <bpmn:timerEventDefinition id="AtExpressionTimer"><bpmn:timeDate>=date and time(due)</bpmn:timeDate></bpmn:timerEventDefinition>
            </bpmn:intermediateCatchEvent>
            <bpmn:sequenceFlow id="ToAfterExpression" sourceRef="Fork" targetRef="AfterExpression" />
            <bpmn:intermediateCatchEvent id="AfterExpression">
              <bpmn:incoming>ToAfterExpression</bpmn:incoming>
              <bpmn:timerEventDefinition id="AfterExpressionTimer"><bpmn:timeDuration>=duration(wait)</bpmn:timeDuration></bpmn:timerEventDefinition>
            </bpmn:intermediateCatchEvent>
          </bpmn:process>
        </bpmn:definitions>
      XML
    end
    let(:execution) { BPMN.new(sources).start(variables: { due: "2031-02-03T04:05:06Z", wait: "PT5M" }) }

    it "should be due at a date and time" do
      _(execution.child_by_step_id("At").timer_expires_at).must_equal Time.utc(2030, 1, 2, 3, 4, 5)
    end

    it "should take a FEEL expression for the date and time" do
      _(execution.child_by_step_id("AtExpression").timer_expires_at).must_equal Time.utc(2031, 2, 3, 4, 5, 6)
    end

    it "should take a FEEL expression for the duration" do
      freeze_time do
        _(execution.child_by_step_id("AfterExpression").timer_expires_at).must_equal Time.current + 5.minutes
      end
    end

    it "should wait until the date" do
      execution.check_expired_timers
      _(execution.child_by_step_id("At")).must_be :waiting?
      travel_to(Time.utc(2030, 1, 2, 3, 4, 6)) { execution.check_expired_timers }
      _(execution.child_by_step_id("At")).must_be :completed?
      _(execution.child_by_step_id("AtExpression")).must_be :waiting?
    end
  end
end
