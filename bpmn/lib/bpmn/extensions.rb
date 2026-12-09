# frozen_string_literal: true

module BPMN
  # A Zeebe extension element. Attributes it doesn't know, as Zeebe adds
  # them, are left out rather than refusing the model.
  class Extension
    include Attributes

    def initialize(attributes = {})
      super(attributes&.select { |name, _value| respond_to?(:"#{name}=") })
    end
  end
end

module Zeebe
  class AssignmentDefinition < BPMN::Extension
    attr_accessor :assignee, :candidate_groups, :candidate_users
  end

  class CalledElement < BPMN::Extension
    attr_accessor :process_id, :propagate_all_child_variables, :propagate_all_parent_variables

    def initialize(attributes = {})
      super(attributes.except(:propagate_all_child_variables))

      @propagate_all_parent_variables = BPMN.boolean(attributes[:propagate_all_parent_variables], default: true)
      @propagate_all_child_variables = BPMN.boolean(attributes[:propagate_all_child_variables], default: true)
    end
  end

  class CalledDecision < BPMN::Extension
    attr_accessor :decision_id, :result_variable
  end

  class FormDefinition < BPMN::Extension
    attr_accessor :form_key, :form_id, :external_reference, :binding_type, :version_tag
  end

  class IoMapping < BPMN::Extension
    attr_reader :inputs, :outputs

    def initialize(attributes = {})
      super(attributes.except(:input, :output))

      @inputs = DMN.wrap(attributes[:input]).map { |atts| Parameter.new(atts) } if attributes[:input]&.empty? == false
      @outputs = DMN.wrap(attributes[:output]).map { |atts| Parameter.new(atts) } if attributes[:output]&.empty? == false
    end
  end

  class Parameter < BPMN::Extension
    attr_accessor :source, :target
  end

  class Script < BPMN::Extension
    attr_accessor :expression, :result_variable
  end

  class Subscription < BPMN::Extension
    attr_accessor :correlation_key
  end

  class TaskDefinition < BPMN::Extension
    attr_accessor :type, :retries
  end

  class TaskHeaders < BPMN::Extension
    attr_accessor :headers

    def initialize(attributes = {})
      super(attributes.except(:header))

      @headers = {}
      DMN.wrap(attributes[:header]).each { |header| @headers[header[:key]] = header[:value] }
    end
  end

  class PriorityDefinition < BPMN::Extension
    attr_accessor :priority
  end

  class TaskSchedule < BPMN::Extension
    attr_accessor :due_date, :follow_up_date
  end
end
