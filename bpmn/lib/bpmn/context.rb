# frozen_string_literal: true

module BPMN
  class Context
    attr_reader :sources, :processes, :decisions, :services, :executions
    attr_reader :bpmn_definitions, :dmn_definitions

    def initialize(sources = [], processes: [], decisions: [], services: {})
      @sources = Array.wrap(sources)
      @processes = Array.wrap(processes)
      @bpmn_definitions = []
      @dmn_definitions = []
      @decisions = Array.wrap(decisions)
      @services = BPMN.config.services.merge(services)

      @sources.each do |source|
        if source.include?("http://www.omg.org/spec/DMN/20180521/DC/")
          definitions = DMN.definitions_from_xml(source)
          @dmn_definitions << definitions
          @decisions += definitions.decisions
        else
          @processes += BPMN.processes_from_xml(source)
        end
      end

      @executions = []
    end

    def start(process_id: nil, start_event_id: nil, variables: {})
      process = process_id ? process_by_id(process_id) : default_process
      raise ExecutionError.new(process_id ? "Process #{process_id} not found." : "No default process found.") if process.blank?
      Execution.start(context: self, process: process, start_event_id: start_event_id, variables: variables)
    end

    # Publishes a message to every process started or restored in this
    # context: in each, it goes to the first event waiting for it with the
    # same correlation key (see Execution#message_catcher). Returns the
    # executions it reached. To start processes with a message start event,
    # see start_with_message.
    def throw_message(message_name, correlation_key: nil, variables: {})
      executions.reject(&:ended?).select do |execution|
        catcher = execution.message_catcher(message_name, correlation_key)
        catcher&.signal(variables)
        catcher.present?
      end.tap do |reached|
        notify_listener(:message_thrown, message_name: message_name, correlation_key: correlation_key, executions: reached)
      end
    end

    def start_with_message(message_name:, variables: {})
      [].tap do |executions|
        processes.map do |process|
          process.start_events.map do |start_event|
            start_event.message_event_definitions.map do |message_event_definition|
              if message_name == message_event_definition.message_name
                Execution.start(context: self, process: process, variables: variables, start_event_id: start_event.id).tap { |execution| executions.push execution }
              end
            end
          end
        end
      end
    end

    def start_with_signal(signal_name:, variables: {})
      [].tap do |executions|
        processes.each do |process|
          process.start_events.each do |start_event|
            if start_event.signal_event_definitions.any? { |signal_event_definition| signal_event_definition.signal_name == signal_name }
              Execution.start(context: self, process: process, variables: variables, start_event_id: start_event.id).tap { |execution| executions.push execution }
            end
          end
        end
      end
    end

    # Starts every process at each conditional start event whose condition
    # is true for the given variables. A condition that fails to evaluate
    # counts as false and is reported to the listener as :condition_failed.
    def start_with_conditions(variables: {})
      [].tap do |executions|
        processes.each do |process|
          process.start_events.each do |start_event|
            if start_event.conditional? && start_condition_met?(start_event, variables.with_indifferent_access)
              Execution.start(context: self, process: process, variables: variables, start_event_id: start_event.id).tap { |execution| executions.push execution }
            end
          end
        end
      end
    end

    # When a timer start event next fires after `after`, for an external
    # scheduler to call start_with_timers then; nil when none ever does.
    # `deployed_at` is when the definitions were deployed, which a duration
    # and a cycle without a start count from.
    def next_timer_start_at(after: Time.current, deployed_at: nil)
      timer_start_events.filter_map do |_process, start_event|
        start_event.timer_event_definition.next_start_after(after, deployed_at: deployed_at)
      end.min
    end

    # Starts a process at each timer start event that fired after `after`
    # and by `now`: the scheduler passes when it last called. A timer that
    # fired more than once in that time starts one process. Returns the
    # executions started.
    def start_with_timers(after:, now: Time.current, deployed_at: nil, variables: {})
      timer_start_events.filter_map do |process, start_event|
        due = start_event.timer_event_definition.next_start_after(after, deployed_at: deployed_at)
        next unless due && due <= now

        Execution.start(context: self, process: process, variables: variables, start_event_id: start_event.id)
      end
    end

    def restore(execution_state)
      Execution.deserialize(execution_state, context: self).tap do |execution|
        executions << execution
      end
    end

    def notify_listener(*args)
      BPMN.config.listener&.call(args)
    end

    def default_process
      raise "Multiple processes defined, must identify process" if processes.size > 1
      processes.first
    end

    def process_by_id(id)
      processes.each do |process|
        return process if process.id == id
        process.sub_processes.each do |sub_process|
          return sub_process if sub_process.id == id
        end
      end
      nil
    end

    def element_by_id(id)
      processes.each do |process|
        element = process.element_by_id(id)
        return element if element
      end
      nil
    end

    def execution_by_id(id)
      executions.find { |e| e.id == id }
    end

    def execution_by_step_id(step_id)
      executions.find { |e| e.step.id == step_id }
    end

    def decision_by_id(id)
      decisions.find { |d| d.id == id }
    end

    def dmn_definitions_by_decision_id(decision_id)
      dmn_definitions.find { |definitions| definitions.decisions.find { |decision| decision.id == decision_id } }
    end

    def inspect
      parts = ["#<Context"]
      parts << "@processes=#{processes.inspect}" if processes.present?
      parts << "@decisions=#{decisions.inspect}" if decisions.present?
      parts << "@executions=#{executions.inspect}" if executions.present?
      parts.join(" ") + ">"
    end

    private

    # Each process's timer start events, with the process.
    def timer_start_events
      processes.flat_map { |process| process.start_events.select(&:timer?).map { |start_event| [process, start_event] } }
    end

    def start_condition_met?(start_event, variables)
      start_event.conditional_event_definition.met?(variables)
    rescue StandardError => e
      notify_listener(:condition_failed, start_event: start_event, error: e)
      false
    end
  end
end
