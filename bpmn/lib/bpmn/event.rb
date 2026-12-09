# frozen_string_literal: true

module BPMN
  class Event < Step
    attr_accessor :event_definitions

    # Each kind of event definition, in the order an event executes them.
    # Each gives an event `<kind>_event_definition` (the first),
    # `<kind>_event_definitions` and `<kind>?`.
    DEFINITIONS = {
      conditional: ConditionalEventDefinition,
      message:     MessageEventDefinition,
      signal:      SignalEventDefinition,
      error:       ErrorEventDefinition,
      escalation:  EscalationEventDefinition,
      terminate:   TerminateEventDefinition,
      timer:       TimerEventDefinition,
      compensate:  CompensateEventDefinition,
      link:        LinkEventDefinition,
    }.freeze

    DEFINITIONS.each do |kind, klass|
      define_method(:"#{kind}_event_definitions") { event_definitions.grep(klass) }
      define_method(:"#{kind}_event_definition") { event_definitions.find { |definition| definition.is_a?(klass) } }
      define_method(:"#{kind}?") { event_definitions.any?(klass) }
    end

    def initialize(attributes = {})
      keys = DEFINITIONS.keys.map { |kind| :"#{kind}_event_definition" }
      super(attributes.except(*keys))

      # An empty element (`<bpmn:compensateEventDefinition />`) is read as
      # nil: a definition with no attributes.
      @event_definitions = DEFINITIONS.flat_map do |kind, klass|
        key = :"#{kind}_event_definition"
        next [] unless attributes.key?(key)

        DMN.wrap(attributes[key] || {}).map { |definition| klass.new(definition || {}) }
      end
    end

    def catcher?
      true
    end

    def catching?
      false
    end

    def throwing?
      false
    end

    def none?
      event_definitions.empty?
    end

    def execute(execution)
      event_definitions.each { |event_definition| event_definition.execute(execution) }
    end

    # Whether a catching event that just fired waits for its trigger again,
    # as in Zeebe: a non-interrupting one does while its scope is active,
    # except a timer, which only repeats through a cycle.
    def rearms?(execution)
      !interrupting? && (!timer? || timer_event_definition.repeats?(execution))
    end

    def interrupting?
      true
    end

    private

    # Carries over to a re-armed event what its previous firing leaves: a
    # condition must turn false before firing again; a cycle timer is due an
    # interval after the last time.
    def carry_over(previous, rearmed)
      rearmed.condition_disarmed = true if conditional?
      timer_event_definition.repeat(previous, rearmed) if timer?
    end
  end

  class StartEvent < Event
    attr_writer :interrupting
    attr_accessor :event_sub_process

    def initialize(attributes = {})
      super(attributes.except(:is_interrupting))

      @interrupting = BPMN.boolean(attributes[:is_interrupting], default: true)
    end

    def catching?
      true
    end

    # The start event of an event subprocess waits, armed, in the scope
    # around it (see Execution#arm) until its trigger.
    def execute(execution)
      super
      if execution.event_trigger?
        execution.wait
        execution.check_conditions if conditional?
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
      scope.children.each { |child| child.terminate unless child.equal?(execution) || child.ended? } if interrupting?
      execution.status = "started"
      execution.end
      Execution.new(context: execution.context, step: event_sub_process, parent: scope, start_event_id: id).tap do |sub_process|
        scope.children.push sub_process
        sub_process.start
      end
      rearm(execution) if rearms?(execution)
    end

    def interrupting?
      @interrupting
    end

    private

    def rearm(execution)
      return if execution.parent.ended?

      carry_over(execution, execution.parent.arm(self))
    end
  end

  class IntermediateThrowEvent < Event

    def throwing?
      true
    end

    # An interrupting catcher around the thrower ends it; one throwing
    # compensation waits for the handlers.
    def execute(execution)
      super
      leave(execution) unless execution.ended? || execution.waiting?
    end
  end

  class IntermediateCatchEvent < Event

    def catching?
      true
    end

    def execute(execution)
      super
      return leave(execution) if link? # reached by its link: nothing to wait for

      execution.wait
      execution.check_conditions if conditional?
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
    # For a compensation boundary event: the activity that compensates its
    # host, linked by an association.
    attr_accessor :compensation_handler

    def initialize(attributes = {})
      super(attributes.except(:attached_to_ref, :cancel_activity))

      @attached_to_ref = attributes[:attached_to_ref]
      @cancel_activity = BPMN.boolean(attributes[:cancel_activity], default: true)
    end

    def catching?
      true
    end

    def execute(execution)
      super
      execution.wait
      execution.check_conditions if conditional?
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

    def throwing?
      true
    end

    # An interrupting catcher around the thrower ends it; an error nothing
    # catches leaves it with an incident, not ended; one throwing
    # compensation waits for the handlers.
    def execute(execution)
      super
      execution.end(true) unless execution.ended? || execution.incident? || execution.waiting?
    end
  end
end
