# frozen_string_literal: true

module BPMN
  class Process < Step
    attr_writer :executable

    def executable?
      @executable
    end

    attr_accessor :start_events, :end_events, :intermediate_catch_events, :intermediate_throw_events, :boundary_events
    attr_accessor :tasks, :user_tasks, :service_tasks, :script_tasks, :send_tasks, :receive_tasks, :manual_tasks, :business_rule_tasks, :call_activities
    attr_accessor :sub_processes, :ad_hoc_sub_processes
    attr_accessor :sequence_flows, :message_flows, :associations, :data_associations, :data_inputs, :data_outputs
    attr_accessor :data_objects, :data_stores, :data_stores_references
    attr_accessor :gateways, :exclusive_gateways, :parallel_gateways, :inclusive_gateways, :event_based_gateways, :complex_gateways

    attr_accessor :parent

    def initialize(attributes = {})
      super(attributes.slice(:id, :name, :extension_elements, :incoming, :outgoing, :default, :multi_instance_loop_characteristics))

      @executable = BPMN.boolean(attributes[:is_executable], default: false)

      @start_events = DMN.wrap(attributes[:start_event]).map { |se| StartEvent.new(se) }
      @end_events = DMN.wrap(attributes[:end_event]).map { |ee| EndEvent.new(ee) }
      @intermediate_catch_events = DMN.wrap(attributes[:intermediate_catch_event]).map { |ice| IntermediateCatchEvent.new(ice) }
      @intermediate_throw_events = DMN.wrap(attributes[:intermediate_throw_event]).map { |ite| IntermediateThrowEvent.new(ite) }
      @boundary_events = DMN.wrap(attributes[:boundary_event]).map { |be| BoundaryEvent.new(be) }
      @tasks = DMN.wrap(attributes[:task]).map { |t| Task.new(t) }
      @user_tasks = DMN.wrap(attributes[:user_task]).map { |ut| UserTask.new(ut) }
      @service_tasks = DMN.wrap(attributes[:service_task]).map { |st| ServiceTask.new(st) }
      @send_tasks = DMN.wrap(attributes[:send_task]).map { |st| SendTask.new(st) }
      @receive_tasks = DMN.wrap(attributes[:receive_task]).map { |rt| ReceiveTask.new(rt) }
      @manual_tasks = DMN.wrap(attributes[:manual_task]).map { |mt| ManualTask.new(mt) }
      @script_tasks = DMN.wrap(attributes[:script_task]).map { |st| ScriptTask.new(st) }
      @business_rule_tasks = DMN.wrap(attributes[:business_rule_task]).map { |brt| BusinessRuleTask.new(brt) }
      @call_activities = DMN.wrap(attributes[:call_activity]).map { |ca| CallActivity.new(ca) }
      @sub_processes = DMN.wrap(attributes[:sub_process]).map { |sp| SubProcess.new(sp) }
      @ad_hoc_sub_processes = DMN.wrap(attributes[:ad_hoc_sub_process]).map { |ahsp| AdHocSubProcess.new(ahsp) }
      @exclusive_gateways = DMN.wrap(attributes[:exclusive_gateway]).map { |eg| ExclusiveGateway.new(eg) }
      @parallel_gateways = DMN.wrap(attributes[:parallel_gateway]).map { |pg| ParallelGateway.new(pg) }
      @inclusive_gateways = DMN.wrap(attributes[:inclusive_gateway]).map { |ig| InclusiveGateway.new(ig) }
      @event_based_gateways = DMN.wrap(attributes[:event_based_gateway]).map { |ebg| EventBasedGateway.new(ebg) }
      @sequence_flows = DMN.wrap(attributes[:sequence_flow]).map { |sf| SequenceFlow.new(sf) }
      @associations = DMN.wrap(attributes[:association]).map { |association| Association.new(association) }
    end

    def elements
      @elements ||= [
        start_events, end_events, intermediate_catch_events, intermediate_throw_events, boundary_events,
        tasks, user_tasks, service_tasks, send_tasks, receive_tasks, manual_tasks, script_tasks, business_rule_tasks, call_activities,
        sub_processes, ad_hoc_sub_processes,
        exclusive_gateways, parallel_gateways, inclusive_gateways, event_based_gateways,
        sequence_flows,
      ].flatten(1).to_h { |element| [element.id, element] }
    end

    # Resolves the ids elements refer to each other by. A reference to
    # nothing raises InvalidDefinitions, naming the element. Flows are wired
    # from their sourceRef and targetRef, the spec's own; `<incoming>` and
    # `<outgoing>`, which a modeler writes too, only order them.
    def wire_references(definitions)
      elements.values.each do |element|
        if element.is_a?(Step)
          element.incoming = element.incoming.map { |id| reference(element, "incoming flow", id) }
          element.outgoing = element.outgoing.map { |id| reference(element, "outgoing flow", id) }

          if element.is_a?(Event)

            element.event_definitions.each do |event_definition|
              if event_definition.is_a?(MessageEventDefinition)
                event_definition.message = defined(element, "message", event_definition.message_ref) { definitions.message_by_id(_1) }
              elsif event_definition.is_a?(SignalEventDefinition)
                event_definition.signal = defined(element, "signal", event_definition.signal_ref) { definitions.signal_by_id(_1) }
              elsif event_definition.is_a?(ErrorEventDefinition)
                event_definition.error = defined(element, "error", event_definition.error_ref) { definitions.error_by_id(_1) }
              elsif event_definition.is_a?(EscalationEventDefinition)
                event_definition.escalation = defined(element, "escalation", event_definition.escalation_ref) { definitions.escalation_by_id(_1) }
              end
            end

            if element.is_a?(BoundaryEvent)
              host_element = reference(element, "host (attachedToRef)", element.attached_to_ref)
              host_element.attachments << element
              element.attached_to = host_element
              if element.compensate?
                association = associations.find { |candidate| candidate.source_ref == element.id }
                element.compensation_handler = element_by_id(association&.target_ref)
              end
            end

          end

          element.message = defined(element, "message", element.message_ref) { definitions.message_by_id(_1) } if element.is_a?(ReceiveTask)

          if element.is_a?(Gateway)
            element.default = element.default_ref && reference(element, "default flow", element.default_ref)
          end

          if element.is_a?(SubProcess)
            element.wire_references(definitions)
            element.start_events.each { |start_event| start_event.event_sub_process = element } if element.triggered_by_event?
          end

        elsif element.is_a?(SequenceFlow)
          element.source = reference(element, "source (sourceRef)", element.source_ref)
          element.target = reference(element, "target (targetRef)", element.target_ref)
        end
      end

      sequence_flows.each do |flow|
        flow.source.outgoing << flow unless flow.source.outgoing.include?(flow)
        flow.target.incoming << flow unless flow.target.incoming.include?(flow)
      end

      catches = link_catch_events
      intermediate_throw_events.flat_map(&:link_event_definitions).each do |link|
        link.target = catches.find { |event| event.link_event_definition.name == link.name }
      end
    end

    # The catch events here with a link, which a throw event's link of the
    # same name goes on at.
    def link_catch_events
      intermediate_catch_events.select(&:link?)
    end

    # The element an id names, here; raises if there's none.
    def reference(element, what, id)
      element_by_id(id) or raise InvalidDefinitions, "#{BPMN.element_name(element)}: its #{what} #{id.inspect} isn't in #{BPMN.element_name(self)}."
    end

    # The definition (message, signal, ...) a ref names, nil for no ref;
    # raises for a ref to nothing.
    def defined(element, what, ref)
      return if ref.nil?

      yield(ref) or raise InvalidDefinitions, "#{BPMN.element_name(element)}: its #{what} #{ref.inspect} isn't defined."
    end

    def element_by_id(id)
      elements[id]
    end

    # An element here or in any subprocess below.
    def deep_element_by_id(id)
      element_by_id(id) || sub_processes.lazy.filter_map { |sub_process| sub_process.deep_element_by_id(id) }.first
    end

    # The subprocesses started by an event rather than a flow.
    def event_sub_processes
      sub_processes.select(&:triggered_by_event?)
    end

    # Arms the start events of this process's event subprocesses in the
    # execution that runs it.
    def arm_event_sub_processes(execution)
      event_sub_processes.each { |sub_process| sub_process.start_events.each { |start_event| execution.arm(start_event) } }
    end

    def default_start_event
      start_events.find { |se| se.event_definitions.empty? }
    end

    # Arms the event subprocesses in this scope, then starts at the start
    # event asked for, or the one without an event definition.
    def execute(execution)
      arm_event_sub_processes(execution)

      if execution.start_event_id
        start_event = element_by_id(execution.start_event_id)
        raise ExecutionError.new("Start event #{execution.start_event_id} not found in process #{id}.") unless start_event.is_a?(StartEvent)
      else
        start_event = default_start_event
        raise ExecutionError.new("Process #{id} has no start event without an event definition; start it by message, signal or condition.") if start_event.nil?
      end
      execution.execute_step(start_event)
    end

    def inspect
      parts = ["#<#{self.class.name.gsub(/BPMN::/, "")} @id=#{id.inspect} @name=#{name.inspect} @executable=#{executable?.inspect}"]
      parts << "@parent=#{parent.inspect}" if parent
      event_attrs = (start_events + intermediate_catch_events + intermediate_throw_events + boundary_events + end_events).compact
      parts << "@events=#{event_attrs.inspect}" unless event_attrs.empty?
      activity_attrs = (tasks + user_tasks + service_tasks + script_tasks + business_rule_tasks + call_activities).compact
      parts << "@activities=#{activity_attrs.inspect}" unless activity_attrs.empty?
      gateway_attrs = (exclusive_gateways + parallel_gateways + inclusive_gateways + event_based_gateways).compact
      parts << "@gateways=#{gateway_attrs.inspect}" unless gateway_attrs.empty?
      sub_process_attrs = (sub_processes + ad_hoc_sub_processes).compact
      parts << "@sub_processes=#{sub_process_attrs.inspect}" unless sub_process_attrs.empty?
      parts << "@sequence_flows=#{sequence_flows.inspect}" unless sequence_flows.empty?
      parts.join(" ") + ">"
    end
  end

  class SubProcess < Process
    attr_accessor :triggered_by_event, :attachments

    def initialize(attributes = {})
      super(attributes.except(:triggered_by_event, :attachments))

      @executable = false
      @triggered_by_event = attributes[:triggered_by_event]
      @attachments = []
    end

    def triggered_by_event?
      BPMN.boolean(triggered_by_event, default: false)
    end

    def execution_ended(execution)
      leave(execution)
    end
  end

  class AdHocSubProcess < SubProcess

  end

  class CallActivity < Activity

    # Whether the called process starts with a copy of the caller's
    # variables, before the input mappings. Zeebe's default is yes.
    def propagate_all_parent_variables?
      extension_elements&.called_element&.propagate_all_parent_variables != false
    end

    # Whether all the called process's variables come back, when there are
    # no output mappings. Zeebe's default is yes.
    def propagate_all_child_variables?
      extension_elements&.called_element&.propagate_all_child_variables != false
    end

    def execute(execution)
      process_id = execution.evaluate_expression(extension_elements&.called_element&.process_id)

      execution.wait

      process = execution.context.process_by_id(process_id) if process_id
      unless process
        return execution.raise_incident("#{BPMN.element_name(self)}: no process #{process_id.inspect} to call is among the sources.", element_id: id, process_id: process_id)
      end
      # Zeebe doesn't deploy a process that isn't executable, so there's
      # none to call; nor did loading check it (see Definitions).
      unless execution.context.executable_process?(process_id)
        return execution.raise_incident("#{BPMN.element_name(self)}: process #{process_id.inspect} isn't executable (isExecutable is false), so Zeebe wouldn't deploy it to be called.", element_id: id, process_id: process_id)
      end

      start_event = process.default_start_event
      raise ExecutionError.new("Called process #{process.id} has no start event without an event definition.") if start_event.nil?

      process.arm_event_sub_processes(execution)
      execution.execute_step(start_event)
    end
  end
end
