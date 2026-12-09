# frozen_string_literal: true

module BPMN
  class Context
    extend Synchronized

    attr_reader :sources, :processes, :decisions, :services, :executions
    attr_reader :bpmn_definitions, :dmn_definitions, :message_buffer, :time_zone

    # `time_zone` is that of cron expressions, and of dates and times
    # without an offset (see Configuration#time_zone).
    def initialize(sources = [], processes: [], decisions: [], services: {}, time_zone: nil)
      @sources = DMN.wrap(sources)
      @processes = DMN.wrap(processes)
      @bpmn_definitions = []
      @dmn_definitions = []
      @decisions = DMN.wrap(decisions)
      @services = DMN.named(BPMN.config.services).merge(DMN.named(services))

      @sources.each do |source|
        if BPMN.dmn?(source)
          definitions = DMN.definitions_from_xml(source)
          @dmn_definitions << definitions
          @decisions += definitions.decisions
        else
          @processes += BPMN.processes_from_xml(source)
        end
      end

      @executions = []
      @message_buffer = MessageBuffer.new
      @timer_schedule = TimerSchedule.new
      @time_zone = time_zone || BPMN.config.time_zone
      @monitor = Monitor.new
      BPMN.time_zone(@time_zone) or raise ArgumentError, "No time zone #{@time_zone.inspect}."
    end

    # Runs the block holding the context's lock. Every call that changes a
    # context or its executions (start, signal, throw_message, check_timers,
    # run_automated_tasks, ...) holds it, so threads sharing an in-memory
    # context act one at a time; the lock is reentrant. Hold it to make
    # several calls one step, as reading an execution then signalling it.
    #
    # It guards one context in one process only: a host that saves executions
    # and restores them in a context per call must itself see that one call
    # at a time works on each instance (a row lock, say).
    def synchronize(&block)
      @monitor.synchronize(&block)
    end

    # Lets go of the executions that have ended, which the context otherwise
    # keeps, for a context that lives long and starts many. Returns them.
    def forget_ended
      ended, @executions = executions.partition(&:ended?)
      ended
    end

    # The service registered for a task type, nil for none (see
    # Configuration#services).
    def service(type)
      service = services[type.to_s] or return
      service.is_a?(Class) ? service.new : service
    end

    def start(process_id: nil, start_event_id: nil, variables: {})
      process = process_id ? process_by_id(process_id) : default_process
      raise ExecutionError.new("Process #{process_id} not found.") if process.nil?
      raise ExecutionError.new("Process #{process.id} isn't executable (isExecutable=\"false\"): Zeebe wouldn't deploy it.") unless process.executable?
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
        catcher.signal(TypedJSON.load(message.variables))
        notify_listener(:message_thrown, message_name: message.name, correlation_key: message.correlation_key, executions: [process_execution])
        return true
      end
      false
    end

    # What the context keeps between calls besides its executions: the
    # buffered messages and when each timer start event fires next. A host
    # that builds a context per call gives it back with restore_state.
    def serialize_state
      Clock.as_json({ "version" => 1, "messages" => message_buffer.as_json, "timers" => timer_schedule.as_json }).to_json
    end

    def restore_state(state)
      state = JSON.parse(state) if state.is_a?(String)
      version = state.fetch("version", 1)
      raise ExecutionError, "The context state is version #{version}, newer than this engine reads (1): upgrade the bpmn gem." if version > 1

      @message_buffer = MessageBuffer.from_json(state["messages"])
      @timer_schedule = TimerSchedule.from_json(state["timers"])
      self
    end

    def start_with_message(message_name:, variables: {})
      [].tap do |executions|
        processes.select(&:executable?).map do |process|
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
        processes.select(&:executable?).each do |process|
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
        processes.select(&:executable?).each do |process|
          process.start_events.each do |start_event|
            if start_event.conditional? && start_condition_met?(start_event, DMN.named(variables))
              Execution.start(context: self, process: process, variables: variables, start_event_id: start_event.id).tap { |execution| executions.push execution }
            end
          end
        end
      end
    end

    # When the context next has a timer to fire, for an external scheduler
    # to call check_timers then: a timer start event, or a timer a process
    # it started or restored waits on. Nil when there's none.
    def next_timer_at
      [next_timer_start_at, *executions.reject(&:ended?).map(&:next_timer_expires_at)].compact.min
    end

    # Fires every timer that is due: starts the processes whose timer start
    # events are, and fires the timers the processes wait on. Returns the
    # executions started.
    def check_timers(variables: {})
      executions.reject(&:ended?).each(&:check_expired_timers)
      start_with_timers(variables: variables)
    end

    # When a timer start event next fires; nil when none ever does again.
    def next_timer_start_at
      timer_schedule.next_due_at
    end

    # Starts a process at each timer start event that is due, as Zeebe
    # does. The context schedules each one when it first sees it (as on
    # deployment), and anew when its timer changes; the schedule is part of
    # serialize_state. A timer that is due fires once however late it is,
    # and a cycle goes on from then (see TimerEventDefinition#next_start).
    # Returns the executions started.
    def start_with_timers(now: Clock.now, variables: {})
      timer_start_events.filter_map do |process, start_event, entry|
        next unless entry.due_at && entry.due_at <= now

        definition = start_event.timer_event_definition
        entry.due_at, entry.cycles_left = definition.next_start(entry.due_at, entry.cycles_left, now, time_zone: time_zone)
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

    # The process `start` runs without a process_id: the only executable one.
    # Raises when there are several (as in a model with more than one pool)
    # or none.
    def default_process
      executable = processes.select(&:executable?)
      return executable.first if executable.one?
      raise ExecutionError.new("No executable process to start among #{processes.map(&:id).inspect}.") if executable.empty?

      raise ExecutionError.new("Several executable processes: start one by its process_id, one of #{executable.map(&:id).inspect}.")
    end

    # Whether the process with the id, or the one a subprocess with it is
    # in, is executable.
    def executable_process?(id)
      processes.any? { |process| process.executable? && (process.id == id || process.sub_processes.any? { |sub_process| sub_process.id == id }) }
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

    def decision_by_id(id)
      decisions.find { |d| d.id == id }
    end

    def dmn_definitions_by_decision_id(decision_id)
      dmn_definitions.find { |definitions| definitions.decisions.find { |decision| decision.id == decision_id } }
    end

    def inspect
      parts = ["#<Context"]
      parts << "@processes=#{processes.inspect}" unless processes.empty?
      parts << "@decisions=#{decisions.inspect}" unless decisions.empty?
      parts << "@executions=#{executions.inspect}" unless executions.empty?
      parts.join(" ") + ">"
    end

    synchronized :start, :throw_message, :serialize_state, :restore_state, :start_with_message, :start_with_signal,
                 :start_with_conditions, :next_timer_at, :check_timers, :start_with_timers, :restore, :forget_ended

    private

    def buffer(message_name, key, variables, ttl, message_id, process_ids)
      ttl = Clock.span(ttl)
      return unless ttl.positive?

      message_buffer.add(MessageBuffer::Message.new(
        name: message_name, correlation_key: key, variables: TypedJSON.dump(variables), expires_at: Clock.add(Clock.now, ttl),
        message_id: message_id, process_ids: process_ids,
      ))
    end

    # Each process's timer start events, with the process and its entry in
    # the schedule.
    def timer_start_events
      processes.select(&:executable?).flat_map do |process|
        process.start_events.select(&:timer?).map { |start_event| [process, start_event, schedule(process, start_event)] }
      end
    end

    # The timer schedule, with every timer start event in the definitions
    # and only those: as a deployment does in Zeebe, it drops the timers no
    # longer there.
    def timer_schedule
      keys = processes.select(&:executable?).flat_map { |process| process.start_events.select(&:timer?).map { |start_event| "#{process.id}/#{start_event.id}" } }
      @timer_schedule.entries.keep_if { |key, _| keys.include?(key) }
      timer_start_events
      @timer_schedule
    end

    def schedule(process, start_event)
      definition = start_event.timer_event_definition
      entry = @timer_schedule.entries["#{process.id}/#{start_event.id}"]
      return entry if entry&.definition == definition.definition

      due_at, cycles_left = definition.first_start(Clock.now, time_zone: time_zone)
      @timer_schedule.entries["#{process.id}/#{start_event.id}"] = TimerSchedule::Entry.new(due_at: due_at, cycles_left: cycles_left, definition: definition.definition)
    end

    def start_condition_met?(start_event, variables)
      start_event.conditional_event_definition.met?(variables)
    rescue StandardError => e
      notify_listener(:condition_failed, start_event: start_event, error: e)
      false
    end
  end
end
