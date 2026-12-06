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
        execution.throw_escalation(escalation_name)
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
        execution.throw_error(error_name)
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
    # R<count>/<start>/<duration>. No count repeats without end. A cycle can
    # also be a cron expression (see BPMN::Cron), which repeats without end.
    CYCLE = %r{\AR(\d*)/(?:([^/]+)/)?(P[^/]+)\z}

    def execute(execution)
      return unless execution.step.catching?

      if time_cycle
        cycle = cycle(execution)
        if cycle.is_a?(Cron)
          execution.timer_expires_at = cycle.next_after(Time.current)
        else
          count, start, interval = cycle
          execution.timer_expires_at = start || Time.current + interval
          execution.timer_cycles_left = count && count - 1
        end
      else
        execution.timer_expires_at = time_due(execution)
      end
    end

    # True when a cycle timer that just fired has firings left.
    def repeats?(execution)
      time_cycle.present? && (execution.timer_cycles_left.nil? || execution.timer_cycles_left.positive?)
    end

    # Sets a timer armed again after `previous` fired: due an interval after
    # it, with one firing fewer left.
    def repeat(previous, rearmed)
      cycle = cycle(previous)
      if cycle.is_a?(Cron)
        rearmed.timer_expires_at = cycle.next_after(previous.timer_expires_at)
      else
        rearmed.timer_expires_at = previous.timer_expires_at + cycle[2]
        rearmed.timer_cycles_left = previous.timer_cycles_left && previous.timer_cycles_left - 1
      end
    end

    # For a timer start event, which nothing waits on: the first time it
    # fires after `time`, or nil when it never does again. A date fires
    # once; a duration once, that long after `deployed_at`; a cycle at its
    # start, or an interval after `deployed_at` without one, then every
    # interval for its count. Expressions see no variables.
    def next_start_after(time, deployed_at: nil)
      evaluate = ->(expression) { BPMN.evaluate(expression, variables: {}) }
      if time_cycle
        cycle = parse_cycle(evaluate.(time_cycle))
        return cycle.next_after(time) if cycle.is_a?(Cron)

        count, start, interval = cycle
        first = start || anchor(deployed_at) + interval
        next_firing(first, interval, count, time)
      elsif time_date
        due = to_time(evaluate.(time_date))
        due if due > time
      elsif time_duration
        due = anchor(deployed_at) + to_duration(evaluate.(time_duration))
        due if due > time
      end
    end

    private

    # When the timer is due. A date is ISO 8601 and a duration is an ISO
    # 8601 duration, or either is a FEEL expression starting with "=".
    def time_due(execution)
      if time_date
        to_time(execution.evaluate_expression(time_date))
      elsif time_duration
        Time.current + to_duration(execution.evaluate_expression(time_duration))
      else
        Time.current
      end
    end

    def to_time(value)
      value.is_a?(String) ? Time.parse(value) : value.to_time
    end

    def to_duration(value)
      value.is_a?(String) ? ActiveSupport::Duration.parse(value) : value
    end

    def anchor(deployed_at)
      deployed_at or raise ArgumentError, "deployed_at is needed for a timer start event with a duration, or a cycle without a start."
    end

    # The cycle: a Cron, or its count (nil without end), start time (or
    # nil) and interval.
    def cycle(execution)
      parse_cycle(execution.evaluate_expression(time_cycle), execution: execution)
    end

    def parse_cycle(value, execution: nil)
      text = value.to_s.strip
      return Cron.new(text) if Cron.cron?(text)

      match = CYCLE.match(text) or raise ExecutionError.new("Timer cycle #{text.inspect} is neither an ISO 8601 repeating interval such as R3/PT10M nor a cron expression such as 0 0 9 * * MON-FRI.", execution: execution)
      [match[1].presence&.to_i, match[2] && Time.parse(match[2]), ActiveSupport::Duration.parse(match[3])]
    rescue Cron::Invalid => e
      raise ExecutionError.new("Timer cycle #{e.message}.", execution: execution)
    end

    # The first of the firings `first`, `first + interval`, ... (`count` of
    # them, or without end) after `time`. Estimated by the interval in
    # seconds, then corrected, as months and years vary in length.
    def next_firing(first, interval, count, time)
      index = first > time ? 0 : ((time - first) / interval.to_f).floor + 1
      index += 1 while first + (interval * index) <= time
      index -= 1 while index.positive? && first + (interval * (index - 1)) > time
      first + (interval * index) unless count && index >= count
    end
  end
end
