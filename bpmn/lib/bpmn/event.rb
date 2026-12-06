# frozen_string_literal: true

module BPMN
  class Event < Step
    attr_accessor :event_definitions

    def initialize(attributes = {})
      super(attributes.except(:conditional_event_definition, :message_event_definition, :signal_event_definition, :error_event_definition, :escalation_event_definition, :terminate_event_definition, :timer_event_definition))

      @event_definitions = []

      Array.wrap(attributes[:conditional_event_definition]).each do |ced|
        @event_definitions.push ConditionalEventDefinition.new(ced)
      end if attributes[:conditional_event_definition].present?

      Array.wrap(attributes[:message_event_definition]).each do |med|
        @event_definitions.push MessageEventDefinition.new(med)
      end if attributes[:message_event_definition].present?

      Array.wrap(attributes[:signal_event_definition]).each do |sed|
        @event_definitions.push SignalEventDefinition.new(sed)
      end if attributes[:signal_event_definition].present?

      Array.wrap(attributes[:error_event_definition]).each do |eed|
        @event_definitions.push ErrorEventDefinition.new(eed)
      end if attributes[:error_event_definition].present?

      Array.wrap(attributes[:escalation_event_definition]).each do |esed|
        @event_definitions.push EscalationEventDefinition.new(esed)
      end if attributes[:escalation_event_definition].present?

      Array.wrap(attributes[:terminate_event_definition]).each do |ted|
        @event_definitions.push TerminateEventDefinition.new(ted)
      end if attributes[:terminate_event_definition].present?

      Array.wrap(attributes[:timer_event_definition]).each do |ted|
        @event_definitions.push TimerEventDefinition.new(ted)
      end if attributes[:timer_event_definition].present?
    end

    def event_definition_ids
      event_definitions.map(&:id)
    end

    def is_catching?
      false
    end

    def is_throwing?
      false
    end

    def is_none?
      event_definitions.empty?
    end

    def is_conditional?
      conditional_event_definition.present?
    end

    def is_escalation?
      escalation_event_definition.present?
    end

    def is_error?
      error_event_definition.present?
    end

    def is_message?
      !message_event_definitions.empty?
    end

    def is_signal?
      !signal_event_definitions.empty?
    end

    def is_terminate?
      terminate_event_definition.present?
    end

    def is_timer?
      timer_event_definition.present?
    end

    def conditional_event_definition
      event_definitions.find { |ed| ed.is_a?(ConditionalEventDefinition) }
    end

    def escalation_event_definition
      event_definitions.find { |ed| ed.is_a?(EscalationEventDefinition) }
    end

    def escalation_event_definitions
      event_definitions.select { |ed| ed.is_a?(EscalationEventDefinition) }
    end

    def error_event_definitions
      event_definitions.select { |ed| ed.is_a?(ErrorEventDefinition) }
    end

    def error_event_definition
      event_definitions.find { |ed| ed.is_a?(ErrorEventDefinition) }
    end

    def message_event_definitions
      event_definitions.select { |ed| ed.is_a?(MessageEventDefinition) }
    end

    def signal_event_definitions
      event_definitions.select { |ed| ed.is_a?(SignalEventDefinition) }
    end

    def terminate_event_definition
      event_definitions.find { |ed| ed.is_a?(TerminateEventDefinition) }
    end

    def timer_event_definition
      event_definitions.find { |ed| ed.is_a?(TimerEventDefinition) }
    end

    def execute(execution)
      event_definitions.each { |event_definition| event_definition.execute(execution) }
    end

    # Whether a catching event that just fired waits for its trigger again,
    # as in Zeebe: a non-interrupting one does while its scope is active,
    # except a timer, which only repeats through a cycle.
    def rearms?(execution)
      !interrupting? && (!is_timer? || timer_event_definition.repeats?(execution))
    end

    def interrupting?
      true
    end

    private

    # Carries over to a re-armed event what its previous firing leaves: a
    # condition must turn false before firing again; a cycle timer is due an
    # interval after the last time.
    def carry_over(previous, rearmed)
      rearmed.condition_disarmed = true if is_conditional?
      timer_event_definition.repeat(previous, rearmed) if is_timer?
    end
  end

  class StartEvent < Event
    attr_accessor :is_interrupting, :event_sub_process

    def initialize(attributes = {})
      super(attributes.except(:is_interrupting))

      @is_interrupting = attributes[:is_interrupting] != "false"
    end

    def is_catching?
      true
    end

    # The start event of an event subprocess waits, armed, in the scope
    # around it (see Execution#arm) until its trigger.
    def execute(execution)
      super
      if execution.event_trigger?
        execution.wait
        execution.check_conditions if is_conditional?
      else
        leave(execution)
      end
    end

    # Its trigger starts the event subprocess. An interrupting one first ends
    # everything else in the scope; a non-interrupting one runs alongside,
    # and arms again, unless it's a timer that isn't a cycle with firings
    # left.
    def signal(execution)
      scope = execution.parent
      scope.children.each { |child| child.terminate unless child.equal?(execution) || child.ended? } if is_interrupting
      execution.status = "started"
      execution.end
      Execution.new(context: execution.context, step: event_sub_process, parent: scope, start_event_id: id).tap do |sub_process|
        scope.children.push sub_process
        sub_process.start
      end
      rearm(execution) if rearms?(execution)
    end

    def interrupting?
      is_interrupting
    end

    private

    def rearm(execution)
      return if execution.parent.ended?

      carry_over(execution, execution.parent.arm(self))
    end
  end

  class IntermediateThrowEvent < Event

    def is_throwing?
      true
    end

    # An interrupting catcher around the thrower ends it.
    def execute(execution)
      super
      leave(execution) unless execution.ended?
    end
  end

  class IntermediateCatchEvent < Event

    def is_catching?
      true
    end

    def execute(execution)
      super
      execution.wait
      execution.check_conditions if is_conditional?
    end

    def signal(execution)
      cancel_event_based_gateway_alternatives(execution)
      leave(execution)
    end

    private

    def cancel_event_based_gateway_alternatives(execution)
      incoming.each do |flow|
        next unless flow.source.is_a?(EventBasedGateway) && execution.tokens_in.include?(flow.id)
        flow.source.cancel_waiting_events(execution)
      end
    end
  end

  class BoundaryEvent < Event
    attr_accessor :attached_to_ref, :attached_to, :cancel_activity

    def initialize(attributes = {})
      super(attributes.except(:attached_to_ref, :cancel_activity))

      @attached_to_ref = attributes[:attached_to_ref]
      @cancel_activity = true
      if attributes[:cancel_activity].present?
        @cancel_activity = attributes[:cancel_activity] == "false" ? false : true
      end
    end

    def is_catching?
      true
    end

    def execute(execution)
      super
      execution.wait
      execution.check_conditions if is_conditional?
    end

    # The host's end terminates its waiting boundary events, so this one stops
    # waiting first, to complete rather than be terminated with them.
    def signal(execution)
      execution.status = "started"
      execution.attached_to.terminate if cancel_activity
      leave(execution)
      rearm(execution) if rearms?(execution)
    end

    def interrupting?
      cancel_activity
    end

    private

    # Attaches the event to its host again, while the host is active.
    def rearm(execution)
      host = execution.attached_to
      return if host.nil? || host.ended?

      rearmed = execution.parent.execute_step(self, attached_to: host)
      carry_over(execution, rearmed) if rearmed.waiting?
    end
  end

  class EndEvent < Event

    def is_throwing?
      true
    end

    # An interrupting catcher around the thrower ends it; an error nothing
    # catches leaves it with an incident, not ended.
    def execute(execution)
      super
      execution.end(true) unless execution.ended? || execution.incident?
    end
  end
end
