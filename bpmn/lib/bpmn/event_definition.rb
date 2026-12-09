# frozen_string_literal: true

module BPMN
  class EventDefinition < Element
    def execute(execution)
    end
  end

  # Compensation: thrown, it runs the compensation handlers of the
  # activities completed in the thrower's scope (see Execution#compensate),
  # or only of `activity_ref`; on a boundary event, it links the activity
  # to its handler, through an association.
  class CompensateEventDefinition < EventDefinition
    attr_accessor :activity_ref

    def initialize(attributes = {})
      super(attributes.except(:activity_ref, :wait_for_completion))

      @activity_ref = attributes[:activity_ref]
    end

    def execute(execution)
      execution.compensate(activity_ref) if execution.step.throwing?
    end
  end

  class ConditionalEventDefinition < EventDefinition
    attr_accessor :variable_name, :variable_events, :condition

    def initialize(attributes = {})
      super(attributes.except(:variable_name, :variable_events, :condition))

      @variable_name = attributes[:variable_name]
      @variable_events = attributes[:variable_events]
      @condition = attributes[:condition]
    end

    def execute(execution)
      return unless execution.step.catching?

      execution.condition = condition
      # Reported once, as the event starts waiting: such a condition is never met.
      unless feel? || execution.step.is_a?(StartEvent)
        execution.context.notify_listener(:condition_failed, execution: execution, error: not_feel_error)
      end
    end

    # Raises when the condition can't be evaluated.
    def met?(variables)
      raise not_feel_error unless feel?

      BPMN.evaluate(condition, variables: variables) == true
    end

    def feel?
      BPMN.feel?(condition)
    end

    private

    def not_feel_error
      ExecutionError.new("Condition #{condition.inspect} is not a FEEL expression starting with \"=\", so it is never met.")
    end
  end

  class EscalationEventDefinition < EventDefinition
    attr_accessor :escalation_ref, :escalation

    def initialize(attributes = {})
      super(attributes.except(:escalation_ref))

      @escalation_ref = attributes[:escalation_ref]
    end

    def execute(execution)
      if execution.step.throwing?
        execution.throw_escalation(escalation&.thrown_as)
      else
        execution.escalation_names.push escalation_name
      end
    end

    def escalation_id
      escalation&.id
    end

    def escalation_name
      escalation&.name
    end

    # What a catcher catches: the escalation's code or name (either
    # throws it), or for one with no escalation, any (nil).
    def caught
      escalation ? [escalation.escalation_code, escalation.name].compact : [nil]
    end
  end

  class ErrorEventDefinition < EventDefinition
    attr_accessor :error_ref, :error
    attr_accessor :error_code_variable, :error_message_variable

    def initialize(attributes = {})
      super(attributes.except(:error_ref, :error_code_variable, :error_message_variable))

      @error_ref = attributes[:error_ref]
      @error_code_variable = attributes[:error_code_variable]
      @error_message_variable = attributes[:error_message_variable]
    end

    def execute(execution)
      if execution.step.throwing?
        execution.throw_error(error&.thrown_as)
      else
        execution.error_names.push error_name
      end
    end

    def error_id
      error&.id
    end

    def error_name
      error&.name
    end

    # What a catcher catches: the error's code, as Zeebe matches it, or its
    # name; for one with no error, any (nil).
    def caught
      error ? [error.error_code, error.name].compact : [nil]
    end
  end

  class MessageEventDefinition < EventDefinition
    attr_accessor :message_ref, :message

    def initialize(attributes = {})
      super(attributes.except(:message_ref))

      @message_ref = attributes[:message_ref]
    end

    def execute(execution)
      if execution.step.throwing?
        execution.throw_message(message_name, correlation_key: correlation_key(execution))
      else
        execution.message_names.push message_name
        execution.correlation_key = correlation_key(execution)
        # As in Zeebe, a key that's null is an incident, not a catcher of any message.
        if message&.correlation_key && execution.correlation_key.nil?
          execution.raise_incident("#{BPMN.element_name(execution.step)}: its correlation key #{message.correlation_key.inspect} is null.", element_id: execution.step.id)
        end
      end
    end

    # The message's correlation key, evaluated in the execution's scope.
    # Keys are compared as text, as in Zeebe.
    def correlation_key(execution)
      expression = message&.correlation_key
      execution.evaluate_expression(expression)&.to_s if expression
    end

    def message_id
      message&.id
    end

    def message_name
      message&.name
    end
  end

  class SignalEventDefinition < EventDefinition
    attr_accessor :signal_ref, :signal

    def initialize(attributes = {})
      super(attributes.except(:signal_ref))

      @signal_ref = attributes[:signal_ref]
    end

    def execute(execution)
      if execution.step.throwing?
        execution.throw_signal(signal_name)
      else
        execution.signal_names.push signal_name
      end
    end

    def signal_id
      signal&.id
    end

    def signal_name
      signal&.name
    end
  end

  # The scope is terminated by Execution#has_ended when the end event ends.
  class TerminateEventDefinition < EventDefinition
  end

  # A link, as in Zeebe: a throw event with one goes on at the catch event
  # with a link of the same name in its scope, its `target`, as if a flow
  # joined them. The catch event doesn't wait.
  class LinkEventDefinition < EventDefinition
    attr_accessor :target

    def execute(execution)
      return unless execution.step.throwing? && target

      execution.end
      execution.parent.execute_step(target)
    end
  end

  class TimerEventDefinition < EventDefinition
    attr_accessor :time_date, :time_duration_type, :time_duration, :time_cycle

    def initialize(attributes = {})
      super(attributes.except(:time_date, :time_duration, :time_cycle))

      @time_duration_type = attributes[:time_duration_type]
      @time_date = attributes[:time_date]
      @time_duration = attributes[:time_duration]
      @time_cycle = attributes[:time_cycle]
    end

    # An ISO 8601 repeating interval: R<count>/<duration>, or
    # R<count>/<start>/<duration>, the start perhaps with a zone id
    # (`2030-01-01T09:00:00+01:00[Europe/Berlin]`). No count repeats without end. A cycle can
    # also be a cron expression (see BPMN::Cron), which repeats without end.
    CYCLE = %r{\AR(\d*)/(?:([^/\[]+(?:\[[^\]]+\])?)/)?(P[^/]+)\z}

    # A timer whose value isn't a time, duration or cycle (a FEEL value of
    # another kind, or nil) raises an incident, as in Zeebe, and isn't set.
    def execute(execution)
      return unless execution.step.catching?

      now = now_in(execution.context.time_zone)
      if time_cycle
        cycle = cycle(execution)
        if cycle.is_a?(Cron)
          execution.timer_expires_at = cycle.next_after(now)
        else
          count, start, interval = cycle
          execution.timer_expires_at = start || Clock.add(now, interval)
          execution.timer_cycles_left = count && count - 1
        end
      else
        execution.timer_expires_at = time_due(execution, now)
      end
    rescue ArgumentError, ExecutionError => e
      execution.raise_incident("#{BPMN.element_name(execution.step)}: its timer #{definition.to_s.strip.inspect} gives no time: #{e.message}", element_id: execution.step.id)
    end

    # Raises InvalidDefinitions for timer text that isn't an expression and
    # can't be read, as Zeebe refuses it at deployment.
    def check(element)
      [
        [time_cycle,    "cycle",    ->(text) { parse_cycle(text, time_zone: "UTC") }],
        [time_date,     "date",     ->(text) { BPMN.parse_time(text, time_zone: "UTC") }],
        [time_duration, "duration", ->(text) { Clock.span(text) }],
      ].each do |text, what, read|
        text = text.to_s.strip
        next if text.empty? || text.start_with?("=")

        begin
          read.(text)
        rescue ArgumentError, ExecutionError => e
          raise InvalidDefinitions, "#{BPMN.element_name(element)}: its timer #{what} #{text.inspect} can't be read. #{e.message}"
        end
      end
    end

    # True when a cycle timer that just fired has firings left.
    def repeats?(execution)
      !time_cycle.to_s.strip.empty? && (execution.timer_cycles_left.nil? || execution.timer_cycles_left.positive?)
    end

    # Sets a timer armed again after `previous` fired, with one firing fewer
    # left (see following).
    def repeat(previous, rearmed)
      rearmed.timer_expires_at = following(cycle(previous), previous.timer_expires_at, now_in(previous.context.time_zone))
      rearmed.timer_cycles_left = previous.timer_cycles_left && previous.timer_cycles_left - 1
    end

    # What a timer start event's schedule keeps: the text of its timer, so a
    # changed one is scheduled anew.
    def definition
      time_cycle || time_date || time_duration
    end

    # For a timer start event, which nothing waits on, scheduled when the
    # definitions are deployed: when it first fires, and how many firings it
    # has left after that (nil for no end). A date fires then, or at once if
    # it has passed; a duration that long after deployment; a cycle at its
    # start (at once if that has passed), or an interval after deployment.
    # Expressions see no variables.
    def first_start(deployed_at, time_zone:)
      deployed_at = Clock.in_zone(deployed_at, BPMN.time_zone(time_zone))
      value = ->(expression) { BPMN.evaluate(expression, variables: {}) }
      if time_cycle
        cycle = parse_cycle(value.(time_cycle), time_zone: time_zone)
        return [cycle.next_after(deployed_at), nil] if cycle.is_a?(Cron)

        count, start, interval = cycle
        [start || Clock.add(deployed_at, interval), count && count - 1]
      elsif time_date
        [to_time(value.(time_date), time_zone), 0]
      elsif time_duration
        [Clock.add(deployed_at, value.(time_duration)), 0]
      end
    end

    # For a timer start event that fired at `now`, due at `due`: when it
    # fires next, and the firings left after that; nil when it's done.
    def next_start(due, cycles_left, now, time_zone:)
      return if cycles_left&.zero? || time_cycle.nil?

      cycle = parse_cycle(BPMN.evaluate(time_cycle, variables: {}), time_zone: time_zone)
      [following(cycle, due, Clock.in_zone(now, BPMN.time_zone(time_zone))), cycles_left && cycles_left - 1]
    end

    private

    # When a cycle fires after it was due at `due` and fired at `now`: an
    # interval after `due`; or if the timer fired that late, an interval
    # after `now`. A timer fires once however late it is, then goes on
    # from then: Camunda's docs say so of a cycle that starts in the past.
    # A cron expression fires at its next time after `now`.
    def following(cycle, due, now)
      return cycle.next_after([due, now].max) if cycle.is_a?(Cron)

      interval = cycle[2]
      due = Clock.add(due, interval)
      due > now ? due : Clock.add(now, interval)
    end

    # When the timer is due. A date is ISO 8601 and a duration is an ISO
    # 8601 duration, or either is a FEEL expression starting with "=".
    def time_due(execution, now)
      if time_date
        to_time(execution.evaluate_expression(time_date), execution.context.time_zone)
      elsif time_duration
        Clock.add(now, execution.evaluate_expression(time_duration))
      else
        now
      end
    end

    # Now, on the wall clock of the context's time zone, so a duration's
    # days and months are that zone's, whatever the machine's zone.
    def now_in(time_zone)
      Clock.in_zone(Clock.now, BPMN.time_zone(time_zone))
    end

    # A FEEL date and time keeps its zone, and so does a TimeWithZone; one
    # with neither zone nor offset is in the context's time zone, as text is.
    def to_time(value, time_zone)
      return BPMN.parse_time(value, time_zone: time_zone) if value.is_a?(String)
      raise ArgumentError, "#{value.inspect} is not a date and time." unless value.respond_to?(:to_time)
      if value.is_a?(FEEL::DateAndTime) && value.local?
        return Clock.local(BPMN.time_zone(time_zone), value.year, value.month, value.day, value.hour, value.minute, value.second.to_r)
      end

      zone = Clock.zone_of(value)
      zone ? Clock.in_zone(value, zone) : value.to_time
    end

    # The cycle: a Cron, or its count (nil without end), start time (or
    # nil) and interval.
    def cycle(execution)
      parse_cycle(execution.evaluate_expression(time_cycle), time_zone: execution.context.time_zone, execution: execution)
    end

    def parse_cycle(value, time_zone:, execution: nil)
      text = value.to_s.strip
      return Cron.new(text, time_zone: time_zone) if Cron.cron?(text)

      match = CYCLE.match(text) or raise ExecutionError.new("Timer cycle #{text.inspect} is neither an ISO 8601 repeating interval such as R3/PT10M nor a cron expression such as 0 0 9 * * MON-FRI.", execution: execution)
      [(match[1].to_i unless match[1].empty?), match[2] && BPMN.parse_time(match[2], time_zone: time_zone), Clock.span(match[3])]
    rescue Cron::Invalid => e
      raise ExecutionError.new("Timer cycle #{e.message}.", execution: execution)
    end
  end
end
