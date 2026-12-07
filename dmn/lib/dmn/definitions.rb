# frozen_string_literal: true

module DMN
  class Definitions
    attr_reader :id, :name, :namespace, :exporter, :exporter_version, :execution_platform, :execution_platform_version
    attr_reader :decisions, :business_knowledge_models, :decision_services, :input_data, :item_definitions, :imports

    # Elements whose children are kept in order: a list's items and a
    # relation row's cells can be different kinds of expression.
    ORDERED_ELEMENTS = %i[list row].freeze

    # `imports` are the definitions of the models this one imports (see
    # #import).
    def self.from_xml(xml, imports: [])
      json = XmlParser.parse(xml, ordered: ORDERED_ELEMENTS)
      raise SyntaxError, "Not a DMN document: its root element is <#{json.keys.first}>, not <definitions>." unless json.key?(:definitions)

      Definitions.from_json(json[:definitions] || {}, imports: imports)
    end

    # Takes a hash, or a JSON string. Reads both the shape as_json writes
    # (e.g. `decisions:`) and the one from_xml passes in (XmlParser's output
    # inside `definitions:`, e.g. `decision:`), with string or symbol keys.
    # XmlParser's whole output, still wrapped in `definitions:`, is
    # unwrapped.
    def self.from_json(json, imports: [])
      json = JSON.parse(json) if json.is_a?(String)
      raise ArgumentError, "definitions must be a Hash or a JSON string, not #{json.class}" unless json.is_a?(Hash)

      json = DMN.deep_symbolize_keys(json)
      json = json[:definitions] if json.keys == [:definitions] && json[:definitions].is_a?(Hash)
      elements = lambda do |plural, singular, type|
        DMN.elements(json, plural, singular).map { |element| type.from_json(element) }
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
        imports: elements.call(:imports, :import, Import).select(&:dmn?),
      ).import(*imports)
    end

    def initialize(id:, name:, namespace:, exporter:, exporter_version:, execution_platform:, execution_platform_version:, decisions:,
      business_knowledge_models: [], decision_services: [], input_data: [], item_definitions: [], imports: [])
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
      @imports = imports
      @imported = {}
    end

    # Makes the definitions of other models available to this one's
    # imports, which find them by namespace. A model that imports others
    # needs its own imports given too. Returns self.
    def import(*definitions)
      definitions.each { |model| @imported[model.namespace] = model unless model.equal?(self) }
      @functions = @types = nil
      self
    end

    # The model an import refers to, if it was given.
    def imported_model(import)
      @imported[import.namespace]
    end

    # The model's types, for its typeRefs, including those of the models it
    # imports.
    def types
      @types ||= Types.new(item_definitions, imports: linked_imports.to_h { |import, model| [import.name, model.types] })
    end

    # Evaluates a decision, by id or name, after the decisions it requires,
    # to its value: a single output table's output alone, several outputs'
    # as a hash by name (a list of either for a multiple hit policy), a
    # literal expression's value.
    # The variables are the input data; the caller's hash is left as it was.
    # An imported model's input data are given under the import's name, or
    # with the rest for an import without a name; an input that several
    # models import need only be given once.
    #
    # A decision service or business knowledge model, by id or name, is
    # called with the variables named as its parameters, to its value.
    def evaluate(decision_id, variables: {}, already_evaluated_decisions: {})
      inputs = collect_inputs(variables.to_h)
      scope = root_scope(variables.to_h, inputs)
      unless find(decisions, decision_id)
        function = find(decision_services, decision_id) || find(business_knowledge_models, decision_id)
        if function.is_a?(DecisionService)
          value = functions[function.name].call(*service_parameters(function).map { |parameter| parameter.value_in(scope) })
          return FEEL::Value.to_ruby(value)
        elsif function
          callable = functions[function.name]
          return FEEL::Value.to_ruby(callable&.call(*callable.names.map { |name| scope[name] }))
        end
      end

      decision = find(decisions, decision_id)
      FEEL::Value.to_ruby(decision.value_of(evaluate_with_requirements(decision_id, scope, already_evaluated_decisions, inputs)))
    end

    # A decision service's parameter. `namespace` and `import` are set for
    # input data of an imported model, which goes by `local_name` there and
    # by the import's name and it here (`a.person`), or by `local_name`
    # alone for an import without a name.
    ServiceParameter = Struct.new(:name, :type_ref, :local_name, :namespace, :import) do
      def imported?
        !namespace.nil?
      end

      # The parameter's value in a scope built from variables, as evaluate
      # builds it: an imported input under its import's name.
      def value_in(scope)
        return scope[name] unless imported? && import&.named?

        context = scope[import.name]
        context[local_name] if context.respond_to?(:key?)
      end
    end

    # The parameters of a decision service: its input data, then its input
    # decisions (DMN 1.5 section 10.4).
    def service_parameters(service)
      data = service.input_data_ids.each_with_index.map do |id, index|
        required_namespace = service.input_data_namespaces[index]
        if required_namespace.nil? || required_namespace == namespace
          data = find(input_data, id)
          ServiceParameter.new(data&.name || id, data&.type_ref, data&.name || id)
        else
          imported_parameter(required_namespace, id)
        end
      end
      data + service.input_decision_ids.map do |id|
        decision = find(decisions, id)
        ServiceParameter.new(decision&.variable_name || id, decision&.variable&.type_ref)
      end
    end

    def parameter_names(service)
      service_parameters(service).map(&:name)
    end

    def parameter_type_refs(service)
      service_parameters(service).map(&:type_ref)
    end

    # Calls a decision service whose parameters are in the scope: the input
    # decisions are given, not evaluated. Input data of an imported model
    # become that model's inputs, for the imported decisions it requires.
    def call_service(service, scope)
      inputs = {}
      service_parameters(service).select(&:imported?).each do |parameter|
        (inputs[parameter.namespace] ||= {})[parameter.local_name] = scope[parameter.name]
      end
      with_imports(scope, inputs) if inputs.any?

      evaluated = service.input_decision_ids.to_h { |id| [id, true] }
      values = service.output_decision_ids.map do |id|
        decision = find(decisions, id) or return nil
        evaluate_with_requirements(id, scope, evaluated, inputs)
        [decision.variable_name, scope[decision.variable_name]]
      end
      values.one? ? values.first.last : values.to_h
    end

    # The value of a decision of this model, when it's imported by another:
    # `inputs` holds the input data of every model, by namespace.
    def imported_value(decision_id, inputs)
      decision = find(decisions, decision_id) or return nil
      scope = root_scope(inputs[namespace] || {}, inputs)
      decision.value_of(evaluate_with_requirements(decision_id, scope, {}, inputs))
    end

    # The input data of this model and those it imports, by namespace, from
    # variables given as to evaluate. The first value given for an input is
    # kept.
    def collect_inputs(variables, inputs = {}, seen = Set.new)
      return inputs unless seen.add?(namespace)

      variables = DMN.named(variables.to_h)
      own = inputs[namespace] ||= {}
      input_data.each { |data| own[data.name] = variables[data.name] if variables.key?(data.name) && !own.key?(data.name) }
      linked_imports.each do |import, model|
        given = import.named? ? variables[import.name] : variables
        model.collect_inputs(given, inputs, seen) if given.is_a?(Hash)
      end
      inputs
    end

    # The model's business knowledge models and decision services, for the
    # models that import it.
    def exports
      {}.tap do |exports|
        (business_knowledge_models + decision_services).each { |element| exports[element.name] = functions[element.name] }
      end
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
        imports:                    imports.map(&:as_json),
      }
    end

    private

    # By id, or by name, since an element's id is optional.
    def find(elements, key)
      elements.find { |element| element.id == key } || elements.find { |element| element.name == key }
    end

    # A service parameter for input data of the imported model with that
    # namespace, its type named as this model knows it.
    def imported_parameter(required_namespace, id)
      import, model = linked_imports.find { |_import, linked| linked.namespace == required_namespace }
      data = model&.input_data&.find { |element| element.id == id }
      local = data&.name || id
      named = import&.named?
      type_ref = data&.type_ref
      type_ref = "#{import.name}.#{type_ref}" if named && type_ref && !FEEL::AST::TypeExpression::NAMED.key?(type_ref)
      ServiceParameter.new(named ? "#{import.name}.#{local}" : local, type_ref, local, required_namespace, import)
    end

    # The imports whose models were given, with them.
    def linked_imports
      imports.filter_map { |import| (model = imported_model(import)) && [import, model] }
    end

    # The business knowledge models and decision services, as functions by
    # name, those of imported models, and the model's types. They close over
    # this same hash, so each can call the others.
    def functions
      @functions ||= {}.tap do |functions|
        functions[FEEL::TYPES] = types
        linked_imports.each do |import, model|
          if import.named?
            functions[import.name] = model.exports
          else
            model.exports.each { |name, function| functions[name] = function unless functions.key?(name) }
          end
        end
        business_knowledge_models.each { |bkm| functions[bkm.name] = bkm.function(functions) }
        decision_services.each { |service| functions[service.name] = DecisionService::Function.new(service, self, functions) }
      end
    end

    # The scope a decision is evaluated in: the model's functions and types,
    # the values given from Ruby, and the imported models' input data.
    def root_scope(values, inputs)
      with_imports(Expression.scope(functions, FEEL::Value.from_ruby(values)), inputs)
    end

    # The scope with each imported model's input data: under the import's
    # name, with its functions, or with the rest for an import without one.
    def with_imports(scope, inputs)
      linked_imports.each do |import, model|
        values = FEEL::Value.from_ruby(inputs[model.namespace] || {})
        if import.named?
          scope[import.name] = Expression.scope(functions[import.name] || {}, values)
        else
          values.each { |name, value| scope[name] = value unless scope.key?(name) }
        end
      end
      scope
    end

    # Evaluates the required decisions first, adding their values to
    # `scope`, which is shared across the recursion. A decision's value goes
    # by its name; a decision table's outputs also go by their own names, as
    # they did before decisions had values of their own. A decision of an
    # imported model is evaluated in that model, and its value goes in the
    # import's context.
    def evaluate_with_requirements(decision_id, scope, already_evaluated_decisions, inputs)
      decision = find(decisions, decision_id)
      raise EvaluationError, "Decision #{decision_id} not found" unless decision

      decision.information_requirements&.each do |requirement|
        required_decision_id = requirement.required_decision_id or next

        # Before the cache of this model's decisions, which go by id alone.
        required_namespace = requirement.required_decision_namespace
        if required_namespace && required_namespace != namespace
          evaluate_imported(required_namespace, required_decision_id, scope, inputs)
          next
        end

        next if already_evaluated_decisions[required_decision_id]

        required = find(decisions, required_decision_id) or next
        result = evaluate_with_requirements(required_decision_id, scope, already_evaluated_decisions, inputs)
        scope.merge!(result) if result.is_a?(Hash) && required.decision_table
        scope[required.variable_name] = required.value_of(result)
        already_evaluated_decisions[required_decision_id] = true
      end

      result = decision.evaluate_feel(scope)
      scope[decision.variable_name] = decision.value_of(result)
      result
    end

    # Puts the value of an imported model's decision in the import's
    # context, or with the rest for an import without a name.
    def evaluate_imported(required_namespace, decision_id, scope, inputs)
      import, model = linked_imports.find { |_import, linked| linked.namespace == required_namespace }
      decision = model&.decisions&.find { |element| element.id == decision_id } or return

      value = model.imported_value(decision_id, inputs)
      target = import.named? ? (scope[import.name] ||= {}) : scope
      target[decision.variable_name] = value
    end
  end
end
