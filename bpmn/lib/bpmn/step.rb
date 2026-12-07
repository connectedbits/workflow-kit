# frozen_string_literal: true

module BPMN
  class Step < Element
    # Whether the engine runs it, as a service, script or decision task.
    def automated?
      false
    end

    # Whether it waits to catch something thrown: events, and receive tasks.
    def catcher?
      false
    end

    attr_accessor :incoming, :outgoing, :default, :default_ref, :multi_instance

    def initialize(attributes = {})
      super(attributes.except(:incoming, :outgoing, :default, :multi_instance_loop_characteristics))

      @incoming = DMN.wrap(attributes[:incoming])
      @outgoing = DMN.wrap(attributes[:outgoing])
      @default_ref = attributes[:default]
      @multi_instance = MultiInstance.new(attributes[:multi_instance_loop_characteristics]) if attributes[:multi_instance_loop_characteristics]
      @for_compensation = BPMN.boolean(attributes[:is_for_compensation], default: false)
    end

    # A compensation handler, run only by compensation (isForCompensation).
    def for_compensation?
      @for_compensation
    end

    def converging?
      incoming.length > 1
    end

    # A step with no outgoing flows ends its path, like an end event. An
    # instance of a multi-instance activity reports to its body instead.
    def leave(execution)
      return execution.parent.instance_completed(execution) if execution.loop_counter

      execution.end(outgoing.empty?)
      execution.take_all(outgoing_flows(execution))
    end

    def outgoing_flows(execution)
      flows = []
      outgoing.each do |flow|
        result = flow.evaluate(execution) unless default&.id == flow.id
        flows.push flow if result
      end
      flows = [default] if flows.empty? && default
      return flows
    end

    def input_mappings
      extension_elements&.io_mapping&.inputs || []
    end

    def output_mappings
      extension_elements&.io_mapping&.outputs || []
    end
  end

  # A multi-instance activity's loop: Zeebe's
  # `<zeebe:loopCharacteristics>` and the completion condition.
  class MultiInstance
    attr_reader :input_collection, :input_element, :output_collection, :output_element, :completion_condition

    def initialize(attributes)
      attributes = {} unless attributes.is_a?(Hash)
      zeebe = attributes.dig(:extension_elements, :loop_characteristics) || {}
      @sequential = BPMN.boolean(attributes[:is_sequential], default: false)
      @input_collection = zeebe[:input_collection]
      @input_element = zeebe[:input_element]
      @output_collection = zeebe[:output_collection]
      @output_element = zeebe[:output_element]
      @completion_condition = attributes[:completion_condition] unless attributes[:completion_condition].to_s.strip.empty?
    end

    def sequential?
      @sequential
    end
  end

  class Activity < Step
    attr_accessor :attachments

    def initialize(attributes = {})
      super(attributes.except(:attachments))

      @attachments = []
    end
  end
end
