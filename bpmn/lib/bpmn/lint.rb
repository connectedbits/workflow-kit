# frozen_string_literal: true

module BPMN
  # Warnings about models that load but won't run as their author meant:
  # what the engine reads past (Camunda 7 extensions, an inline script) or
  # can only find out about at run time (a called process or decision that
  # isn't there). What can't load at all raises InvalidDefinitions, here as
  # in BPMN.new.
  module Lint
    module_function

    def warnings(sources)
      sources = DMN.wrap(sources).map { |source| source.respond_to?(:read) ? source.read : source.to_s }
      context = Context.new(sources)
      process_ids = context.processes.flat_map { |process| [process.id, *process.sub_processes.map(&:id)] }

      sources.reject { |source| BPMN.dmn?(source) }.filter_map { |source| camunda_7(source) } +
        context.processes.flat_map do |process|
          not_executable = process.executable? ? [] : ["Process #{process.id} isn't executable (isExecutable is false): Zeebe won't deploy it."]
          not_executable + steps(process).filter_map { |step| warning(step, context, process_ids) }
        end
    end

    # Camunda 8's Web Modeler declares the camunda: namespace for its
    # diagramRelationId, so only what a model uses counts.
    CAMUNDA_8_ATTRIBUTES = %w[camunda:diagramRelationId].freeze

    def camunda_7(source)
      used = source.scan(/<(camunda:[\w-]+)|\s(camunda:[\w-]+)\s*=/).flatten.compact.uniq - CAMUNDA_8_ATTRIBUTES
      return if used.empty?

      "Camunda 7 extensions aren't read (#{used.sort.join(", ")}); the engine reads Zeebe's (zeebe:...), as Camunda 8 does."
    end

    def steps(process)
      process.elements.values.flat_map { |element| element.is_a?(SubProcess) ? [element, *steps(element)] : [element] }
    end

    def warning(step, context, process_ids)
      name = BPMN.element_name(step)
      case step
      when ScriptTask
        "#{name} has no zeebe:script expression: it gives nil. An inline <script> isn't run." if step.script.to_s.strip.empty?
      when BusinessRuleTask
        id = step.decision_id
        if id.nil? && step.task_type.to_s.strip.empty?
          "#{name} has neither a zeebe:calledDecision nor a zeebe:taskDefinition."
        elsif id && !id.start_with?("=") && context.decision_by_id(id).nil?
          "#{name} calls decision #{id.inspect}, which no DMN source given has."
        end
      when ServiceTask
        "#{name} has no zeebe:taskDefinition type: no service can run it, so it waits for a signal." if step.task_type.to_s.strip.empty?
      when CallActivity
        id = step.extension_elements&.called_element&.process_id
        if id.to_s.strip.empty?
          "#{name} has no zeebe:calledElement processId."
        elsif !id.start_with?("=") && !process_ids.include?(id)
          "#{name} calls process #{id.inspect}, which no source given has."
        end
      end
    end
  end

  # Warnings about models that load but won't run as their author meant
  # (see Lint). Raises InvalidDefinitions for one that won't load.
  def self.lint(sources)
    Lint.warnings(sources)
  end
end
