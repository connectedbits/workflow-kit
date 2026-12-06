# frozen_string_literal: true

module DMN
  class Definitions
    attr_reader :id, :name, :namespace, :exporter, :exporter_version, :execution_platform, :execution_platform_version
    attr_reader :decisions, :business_knowledge_models, :decision_services, :input_data, :item_definitions

    # Elements whose children are kept in order: a list's items and a
    # relation row's cells can be different kinds of expression.
    ORDERED_ELEMENTS = %i[list row].freeze

    def self.from_xml(xml)
      json = XmlParser.parse(xml, ordered: ORDERED_ELEMENTS)
      Definitions.from_json(json[:definitions])
    end

    # Takes a parsed hash, not a JSON string. Reads both the shape as_json
    # writes (e.g. `decisions:`) and the one from_xml passes in (XmlHasher's
    # output inside `definitions:`, e.g. `decision:`), with string or symbol keys.
    def self.from_json(json)
      json = json.deep_symbolize_keys
      elements = lambda do |plural, singular, type|
        Array.wrap(json[plural] || json[singular]).map { |element| type.from_json(element) }
      end
      Definitions.new(
        id: json[:id], name: json[:name], namespace: json[:namespace], exporter: json[:exporter],
        exporter_version: json[:exporter_version], execution_platform: json[:execution_platform],
        execution_platform_version: json[:execution_platform_version],
        decisions: elements.call(:decisions, :decision, Decision),
        business_knowledge_models: elements.call(:business_knowledge_models, :business_knowledge_model, BusinessKnowledgeModel),
        decision_services: elements.call(:decision_services, :decision_service, DecisionService),
        input_data: elements.call(:input_data, :input_data, InputData),
        item_definitions: elements.call(:item_definitions, :item_definition, ItemDefinition),
      )
    end

    def initialize(id:, name:, namespace:, exporter:, exporter_version:, execution_platform:, execution_platform_version:, decisions:,
                   business_knowledge_models: [], decision_services: [], input_data: [], item_definitions: [])
      @id = id
      @name = name
      @namespace = namespace
      @exporter = exporter
      @exporter_version = exporter_version
      @execution_platform = execution_platform
      @execution_platform_version = execution_platform_version
      @decisions = decisions
      @business_knowledge_models = business_knowledge_models
      @decision_services = decision_services
      @input_data = input_data
      @item_definitions = item_definitions
    end

    # The model's types, for its typeRefs.
    def types
      @types ||= Types.new(item_definitions)
    end

    # Evaluates a decision, by id or name, after the decisions it requires.
    # The variables are the input data; the caller's hash is left as it was.
    # A decision service or business knowledge model, by id or name, is
    # called with the variables named as its parameters, and its value is
    # given under its name.
    def evaluate(decision_id, variables: {}, already_evaluated_decisions: {})
      scope = Expression.scope(functions, FEEL::Number.internal(variables.to_h))
      unless find(decisions, decision_id)
        function = find(decision_services, decision_id) || find(business_knowledge_models, decision_id)
        if function
          callable = functions[function.name]
          value = callable&.call(*callable.names.map { |name| scope[name] })
          return FEEL::Number.external({ function.name => value })
        end
      end

      FEEL::Number.external(evaluate_with_requirements(decision_id, scope, already_evaluated_decisions))
    end

    # The parameters of a decision service: its input data's names, then its
    # input decisions'.
    def parameter_names(service)
      service.input_data_ids.map { |id| find(input_data, id)&.name || id } +
        service.input_decision_ids.map { |id| find(decisions, id)&.variable_name || id }
    end

    # The typeRefs of a decision service's parameters.
    def parameter_type_refs(service)
      service.input_data_ids.map { |id| find(input_data, id)&.type_ref } +
        service.input_decision_ids.map { |id| find(decisions, id)&.variable&.type_ref }
    end

    # Calls a decision service whose parameters are in the scope: the input
    # decisions are given, not evaluated.
    def call_service(service, scope)
      evaluated = service.input_decision_ids.to_h { |id| [id, true] }
      values = service.output_decision_ids.map do |id|
        decision = find(decisions, id) or return nil
        evaluate_with_requirements(id, scope, evaluated)
        [decision.variable_name, scope[decision.variable_name]]
      end
      values.one? ? values.first.last : values.to_h
    end

    def as_json
      {
        id:                         id,
        name:                       name,
        namespace:                  namespace,
        exporter:                   exporter,
        exporter_version:           exporter_version,
        execution_platform:         execution_platform,
        execution_platform_version: execution_platform_version,
        decisions:                  decisions.map(&:as_json),
        business_knowledge_models:  business_knowledge_models.map(&:as_json),
        decision_services:          decision_services.map(&:as_json),
        input_data:                 input_data.map(&:as_json),
        item_definitions:           item_definitions.map(&:as_json),
      }
    end

    private

    # By id, or by name, since an element's id is optional.
    def find(elements, key)
      elements.find { |element| element.id == key } || elements.find { |element| element.name == key }
    end

    # The business knowledge models and decision services, as functions by
    # name, and the model's types. They close over this same hash, so each
    # can call the others.
    def functions
      @functions ||= ActiveSupport::HashWithIndifferentAccess.new.tap do |functions|
        functions[FEEL::TYPES] = types
        business_knowledge_models.each { |bkm| functions[bkm.name] = bkm.function(functions) }
        decision_services.each { |service| functions[service.name] = DecisionService::Function.new(service, self, functions) }
      end
    end

    # Evaluates the required decisions first, adding their values to
    # `scope`, which is shared across the recursion. A decision's value goes
    # by its name; a decision table's outputs also go by their own names, as
    # they did before decisions had values of their own.
    def evaluate_with_requirements(decision_id, scope, already_evaluated_decisions)
      decision = find(decisions, decision_id)
      raise EvaluationError, "Decision #{decision_id} not found" unless decision

      decision.required_decision_ids&.each do |required_decision_id|
        next if already_evaluated_decisions[required_decision_id]

        required = find(decisions, required_decision_id) or next
        result = evaluate_with_requirements(required_decision_id, scope, already_evaluated_decisions)
        scope.merge!(result) if result.is_a?(Hash) && required.decision_table
        scope[required.variable_name] = required.value_of(result)
        already_evaluated_decisions[required_decision_id] = true
      end

      result = decision.evaluate_feel(scope)
      scope[decision.variable_name] = decision.value_of(result)
      result
    end
  end
end
