# frozen_string_literal: true

require "test_helper"

module BPMN
  describe Context do
    describe :listener do
      before { BPMN.config.listener = ->(args) { log << args } }

      let(:sources) { fixture_source("execution_test.bpmn") }
      let(:context) { Context.new(sources) }
      let(:log) { [] }

      it "should pretty print inspect" do
        _(context.inspect).wont_be_nil
      end
    end

    describe :start do
      it "should refuse a process it doesn't have" do
        error = _ { BPMN.new(fixture_source("execution_test.bpmn")).start(process_id: "Nope") }.must_raise ExecutionError
        _(error.message).must_equal "Process Nope not found."
        _ { BPMN.new.start }.must_raise ExecutionError
      end

      it "should need a process id when there are several" do
        two = fixture_source("execution_test.bpmn").sub(%r{</bpmn:process>}, %(</bpmn:process><bpmn:process id="Other" isExecutable="true" />))
        error = _ { BPMN.new(two).start }.must_raise ExecutionError
        _(error.message).must_include %(["Process", "Other"])
      end

      # A collaboration (several pools) often has one executable process.
      it "should start the only executable process, and refuse one that isn't" do
        two = fixture_source("execution_test.bpmn").sub(%r{</bpmn:process>}, %(</bpmn:process><bpmn:process id="Customer" isExecutable="false" />))
        _(BPMN.new(two).start.step.id).must_equal "Process"
        error = _ { BPMN.new(two).start(process_id: "Customer") }.must_raise ExecutionError
        _(error.message).must_include "isn't executable"
      end
    end

    describe :time_zone do
      after { BPMN.config.time_zone = "UTC" }

      it "should be the configured one unless given, and refuse one it doesn't know" do
        BPMN.configure { |config| config.time_zone = "Europe/Berlin" }
        _(BPMN.new.time_zone).must_equal "Europe/Berlin"
        _(BPMN.new(time_zone: "Asia/Tokyo").time_zone).must_equal "Asia/Tokyo"
        _ { BPMN.new(time_zone: "Mars/Olympus") }.must_raise ArgumentError
      end
    end

    it "should restore its state from parsed JSON as well as text" do
      context = BPMN.new
      context.throw_message("Ping", ttl: 1.hour)
      restored = BPMN.new.restore_state(JSON.parse(context.serialize_state))
      _(restored.message_buffer.messages.map(&:name)).must_equal ["Ping"]
    end

    it "should read DMN decisions" do
      _(BPMN.decisions_from_xml(fixture_source("dish.dmn")).map(&:id)).wont_be_empty
    end
  end
end
