# frozen_string_literal: true

module BPMN
  class Context
    attr_reader :sources, :processes, :decisions, :services, :executions
    attr_reader :bpmn_definitions, :dmn_definitions, :message_buffer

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
      @message_buffer = MessageBuffer.new
    end

    def start(process_id: nil, start_event_id: nil, variables: {})
      process = process_id ? process_by_id(process_id) : default_process
      raise ExecutionError.new(process_id ? "Process #{process_id} not found." : "No default process found.") if process.blank?
      Execution.start(context: self, process: process, start_event_id: start_event_id, variables: variables)
    end

    # Publishes a message to the processes started or restored in this
    # context, as Zeebe does: it goes to the first event or receive task
    # waiting for it with the same correlation key (see
    # Execution#message_catcher), in at most one instance of each process.
    # Returns the executions it reached.
    #
    # With a time to live (`ttl`, a duration, seconds, or ISO 8601 text such
    # as "PT1H"), it is also buffered until then: a catcher that starts
    # waiting later in a process it hasn't reached gets it. A message with
    # the `message_id` of one still buffered under the same name is
    # rejected: it reaches nothing, and the listener gets :message_rejected.
    # To start processes with a message start event, see start_with_message.
    def throw_message(message_name, correlation_key: nil, variables: {}, ttl: nil, message_id: nil)
      key = correlation_key&.to_s
      if message_buffer.include?(message_name, message_id)
        notify_listener(:message_rejected, message_name: message_name, correlation_key: key, message_id: message_id)
        return []
      end

      reached = []
      executions.reject(&:ended?).each do |execution|
        next if reached.any? { |other| other.step.id == execution.step.id }

        catcher = execution.message_catcher(message_name, key)
        next unless catcher

        catcher.signal(variables)
        reached << execution
      end
      buffer(message_name, key, variables, ttl, message_id, reached.map { |execution| execution.step.id }) if ttl
      notify_listener(:message_thrown, message_name: message_name, correlation_key: key, executions: reached)
      reached
    end

    # Gives the oldest buffered message a catcher in this process waits for
    # (and that hasn't reached the process yet) to that catcher. True if one
    # was delivered. Called once the process has settled after each step.
    def deliver_buffered_message(process_execution)
      message_buffer.messages.each do |message|
        next if message.process_ids.include?(process_execution.step.id)

        catcher = process_execution.message_catcher(message.name, message.correlation_key) or next
        message.process_ids << process_execution.step.id
        catcher.signal(message.variables)
        notify_listener(:message_thrown, message_name: message.name, correlation_key: message.correlation_key, executions: [process_execution])
        return true
      end
      false
    end

    # The buffered messages, for a host to keep between calls, and to give
    # back with restore_message_buffer.
    def serialize_message_buffer
      message_buffer.as_json.to_json
    end

    def restore_message_buffer(state)
      @message_buffer = MessageBuffer.from_json(state)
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

    def buffer(message_name, key, variables, ttl, message_id, process_ids)
      ttl = ActiveSupport::Duration.parse(ttl) if ttl.is_a?(String)
      return unless ttl.to_f.positive?

      message_buffer.add(MessageBuffer::Message.new(
        name: message_name, correlation_key: key, variables: variables.as_json, expires_at: Time.current + ttl,
        message_id: message_id, process_ids: process_ids,
      ))
    end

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
