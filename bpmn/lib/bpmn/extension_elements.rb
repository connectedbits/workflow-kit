# frozen_string_literal: true

module BPMN
  class ExtensionElements
    VALID_EXTENSION_NAMESPACES = %w[zeebe]

    attr_accessor :assignment_definition, :called_element, :called_decision, :form_definition, :io_mapping, :priority_definition, :properties, :script, :subscription, :task_definition, :task_headers, :task_schedule

    def initialize(attributes = {})
      if attributes[:properties]&.empty? == false
        @properties = {}
        DMN.wrap(attributes[:properties][:property]).each { |property_moddle| @properties[property_moddle[:name]] = property_moddle[:value] }
      end

      @assignment_definition = Zeebe::AssignmentDefinition.new(attributes[:assignment_definition]) if attributes[:assignment_definition]&.empty? == false
      @called_element = Zeebe::CalledElement.new(attributes[:called_element]) if attributes[:called_element]&.empty? == false
      @called_decision = Zeebe::CalledDecision.new(attributes[:called_decision]) if attributes[:called_decision]&.empty? == false
      @form_definition = Zeebe::FormDefinition.new(attributes[:form_definition]) if attributes[:form_definition]&.empty? == false
      @io_mapping = Zeebe::IoMapping.new(attributes[:io_mapping]) if attributes[:io_mapping]&.empty? == false
      @priority_definition = Zeebe::PriorityDefinition.new(attributes[:priority_definition]) if attributes[:priority_definition]&.empty? == false
      @script = Zeebe::Script.new(attributes[:script]) if attributes[:script]&.empty? == false
      @subscription = Zeebe::Subscription.new(attributes[:subscription]) if attributes[:subscription]&.empty? == false
      @task_definition = Zeebe::TaskDefinition.new(attributes[:task_definition]) if attributes[:task_definition]&.empty? == false
      @task_headers = Zeebe::TaskHeaders.new(attributes[:task_headers]) if attributes[:task_headers]&.empty? == false
      @task_schedule = Zeebe::TaskSchedule.new(attributes[:task_schedule]) if attributes[:task_schedule]&.empty? == false
    end
  end
end
