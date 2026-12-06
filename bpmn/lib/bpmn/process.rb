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

      @start_events = Array.wrap(attributes[:start_event]).map { |se| StartEvent.new(se) }
      @end_events = Array.wrap(attributes[:end_event]).map { |ee| EndEvent.new(ee) }
      @intermediate_catch_events = Array.wrap(attributes[:intermediate_catch_event]).map { |ice| IntermediateCatchEvent.new(ice) }
      @intermediate_throw_events = Array.wrap(attributes[:intermediate_throw_event]).map { |ite| IntermediateThrowEvent.new(ite) }
      @boundary_events = Array.wrap(attributes[:boundary_event]).map { |be| BoundaryEvent.new(be) }
      @tasks = Array.wrap(attributes[:task]).map { |t| Task.new(t) }
      @user_tasks = Array.wrap(attributes[:user_task]).map { |ut| UserTask.new(ut) }
      @service_tasks = Array.wrap(attributes[:service_task]).map { |st| ServiceTask.new(st) }
      @send_tasks = Array.wrap(attributes[:send_task]).map { |st| SendTask.new(st) }
      @receive_tasks = Array.wrap(attributes[:receive_task]).map { |rt| ReceiveTask.new(rt) }
      @manual_tasks = Array.wrap(attributes[:manual_task]).map { |mt| ManualTask.new(mt) }
      @script_tasks = Array.wrap(attributes[:script_task]).map { |st| ScriptTask.new(st) }
      @business_rule_tasks = Array.wrap(attributes[:business_rule_task]).map { |brt| BusinessRuleTask.new(brt) }
      @call_activities = Array.wrap(attributes[:call_activity]).map { |ca| CallActivity.new(ca) }
      @sub_processes = Array.wrap(attributes[:sub_process]).map { |sp| SubProcess.new(sp) }
      @ad_hoc_sub_processes = Array.wrap(attributes[:ad_hoc_sub_process]).map { |ahsp| AdHocSubProcess.new(ahsp) }
      @exclusive_gateways = Array.wrap(attributes[:exclusive_gateway]).map { |eg| ExclusiveGateway.new(eg) }
      @parallel_gateways = Array.wrap(attributes[:parallel_gateway]).map { |pg| ParallelGateway.new(pg) }
      @inclusive_gateways = Array.wrap(attributes[:inclusive_gateway]).map { |ig| InclusiveGateway.new(ig) }
      @event_based_gateways = Array.wrap(attributes[:event_based_gateway]).map { |ebg| EventBasedGateway.new(ebg) }
      @sequence_flows = Array.wrap(attributes[:sequence_flow]).map { |sf| SequenceFlow.new(sf) }
      @associations = Array.wrap(attributes[:association]).map { |association| Association.new(association) }
    end

    def elements
      @elements ||= {}.tap do |elements|
        elements.merge!(start_events.index_by(&:id))
        elements.merge!(end_events.index_by(&:id))
        elements.merge!(intermediate_catch_events.index_by(&:id))
        elements.merge!(intermediate_throw_events.index_by(&:id))
        elements.merge!(boundary_events.index_by(&:id))
        elements.merge!(tasks.index_by(&:id))
        elements.merge!(user_tasks.index_by(&:id))
        elements.merge!(service_tasks.index_by(&:id))
        elements.merge!(send_tasks.index_by(&:id))
        elements.merge!(receive_tasks.index_by(&:id))
        elements.merge!(manual_tasks.index_by(&:id))
        elements.merge!(script_tasks.index_by(&:id))
        elements.merge!(business_rule_tasks.index_by(&:id))
        elements.merge!(call_activities.index_by(&:id))
        elements.merge!(sub_processes.index_by(&:id))
        elements.merge!(ad_hoc_sub_processes.index_by(&:id))
        elements.merge!(exclusive_gateways.index_by(&:id))
        elements.merge!(parallel_gateways.index_by(&:id))
        elements.merge!(inclusive_gateways.index_by(&:id))
        elements.merge!(event_based_gateways.index_by(&:id))
        elements.merge!(sequence_flows.index_by(&:id))
      end
    end

    def wire_references(definitions)
      elements.values.each do |element|
        if element.is_a?(Step)
          element.incoming = element.incoming.map { |id| element_by_id(id) }
          element.outgoing = element.outgoing.map { |id| element_by_id(id) }

          if element.is_a?(Event)

            element.event_definitions.each do |event_definition|
              if event_definition.is_a?(MessageEventDefinition)
                event_definition.message = definitions.message_by_id(event_definition.message_ref)
              elsif event_definition.is_a?(SignalEventDefinition)
                event_definition.signal = definitions.signal_by_id(event_definition.signal_ref)
              elsif event_definition.is_a?(ErrorEventDefinition)
                event_definition.error = definitions.error_by_id(event_definition.error_ref)
              elsif event_definition.is_a?(EscalationEventDefinition)
                event_definition.escalation = definitions.escalation_by_id(event_definition.escalation_ref)
              end
            end

            if element.is_a?(BoundaryEvent)
              host_element = element_by_id(element.attached_to_ref)
              host_element.attachments << element
              element.attached_to = host_element
              if element.compensate?
                association = associations.find { |candidate| candidate.source_ref == element.id }
                element.compensation_handler = element_by_id(association&.target_ref)
              end
            end

          end

          element.message = definitions.message_by_id(element.message_ref) if element.is_a?(ReceiveTask)

          if element.is_a?(Gateway)
            element.default = element_by_id(element.default_ref)
          end

          if element.is_a?(SubProcess)
            element.wire_references(definitions)
            element.start_events.each { |start_event| start_event.event_sub_process = element } if element.triggered_by_event?
          end

        elsif element.is_a?(SequenceFlow)
          element.source = element_by_id(element.source_ref)
          element.target = element_by_id(element.target_ref)
        end

        # Not handled participant process ref
      end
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

    def elements_by_type(type)
      elements.select { |e| e.class == type }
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
        raise ExecutionError.new("Process #{id} has no start event without an event definition; start it by message, signal or condition.") if start_event.blank?
      end
      execution.execute_step(start_event)
    end

    def inspect
      parts = ["#<#{self.class.name.gsub(/BPMN::/, "")} @id=#{id.inspect} @name=#{name.inspect} @executable=#{executable?.inspect}"]
      parts << "@parent=#{parent.inspect}" if parent
      event_attrs = (start_events + intermediate_catch_events + intermediate_throw_events + boundary_events + end_events).compact
      parts << "@events=#{event_attrs.inspect}" unless event_attrs.blank?
      activity_attrs = (tasks + user_tasks + service_tasks + script_tasks + business_rule_tasks + call_activities).compact
      parts << "@activities=#{activity_attrs.inspect}" unless activity_attrs.blank?
      gateway_attrs = (exclusive_gateways + parallel_gateways + inclusive_gateways + event_based_gateways).compact
      parts << "@gateways=#{gateway_attrs.inspect}" unless gateway_attrs.blank?
      sub_process_attrs = (sub_processes + ad_hoc_sub_processes).compact
      parts << "@sub_processes=#{sub_process_attrs.inspect}" unless sub_process_attrs.blank?
      parts << "@sequence_flows=#{sequence_flows.inspect}" unless sequence_flows.blank?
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
      return unless process

      start_event = process.default_start_event
      raise ExecutionError.new("Called process #{process.id} has no start event without an event definition.") if start_event.blank?

      process.arm_event_sub_processes(execution)
      execution.execute_step(start_event)
    end
  end
end
