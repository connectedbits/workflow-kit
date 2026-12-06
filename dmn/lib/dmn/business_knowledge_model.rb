# frozen_string_literal: true

module DMN
  # A business knowledge model (DMN 1.5 section 6.3.9): a function, its
  # encapsulated logic, that decisions invoke by its name.
  class BusinessKnowledgeModel
    attr_reader :id, :name, :variable, :encapsulated_logic

    def self.from_json(json)
      json = DMN.symbolize(json)
      json ||= {}
      variable = Variable.from_json(json[:variable]) if json[:variable]
      logic = FunctionDefinition.from_json(json[:encapsulated_logic]) if json.key?(:encapsulated_logic)
      new(id: json[:id], name: json[:name], variable: variable, encapsulated_logic: logic)
    end

    def initialize(id:, name:, variable: nil, encapsulated_logic: nil)
      @id = id
      @name = name
      @variable = variable
      @encapsulated_logic = encapsulated_logic
    end

    # The function, a closure over the other functions of the model. Its
    # variable's type, a function item definition, gives its result's type.
    def function(scope)
      encapsulated_logic&.value(scope, function_type_ref: variable&.type_ref)
    end

    def as_json
      {
        id:                 id,
        name:               name,
        variable:           variable&.as_json,
        encapsulated_logic: encapsulated_logic&.as_json,
      }
    end
  end

  # An input data element (6.3.11): a name for a value the caller supplies.
  class InputData
    attr_reader :id, :name, :type_ref

    def self.from_json(json)
      json = DMN.symbolize(json)
      json ||= {}
      new(id: json[:id], name: json[:name] || json.dig(:variable, :name), type_ref: json[:type_ref] || json.dig(:variable, :type_ref))
    end

    def initialize(id:, name:, type_ref: nil)
      @id = id
      @name = name
      @type_ref = type_ref
    end

    def as_json
      { id: id, name: name, type_ref: type_ref }.compact
    end
  end

  # A decision service (6.3.10): the output decisions, evaluated from the
  # input data and input decisions it takes as parameters, in that order
  # (10.4). Its value is the single output decision's, or a context of each
  # output decision's. Its type, a function item definition, gives the
  # type of that value.
  class DecisionService
    attr_reader :id, :name, :type_ref, :output_decision_ids, :encapsulated_decision_ids, :input_decision_ids, :input_data_ids

    def self.from_json(json)
      json = DMN.symbolize(json)
      json ||= {}
      ids = lambda do |plural, singular|
        Array.wrap(json[plural] || json[singular]).map { |ref| ref.is_a?(Hash) ? InformationRequirement.href_id(ref[:href].to_s) : ref }
      end
      new(id: json[:id], name: json[:name], type_ref: json[:type_ref] || json.dig(:variable, :type_ref),
          output_decision_ids: ids.call(:output_decision_ids, :output_decision),
          encapsulated_decision_ids: ids.call(:encapsulated_decision_ids, :encapsulated_decision),
          input_decision_ids: ids.call(:input_decision_ids, :input_decision),
          input_data_ids: ids.call(:input_data_ids, :input_data))
    end

    def initialize(id:, name:, type_ref: nil, output_decision_ids: [], encapsulated_decision_ids: [], input_decision_ids: [], input_data_ids: [])
      @id = id
      @name = name
      @type_ref = type_ref
      @output_decision_ids = output_decision_ids
      @encapsulated_decision_ids = encapsulated_decision_ids
      @input_decision_ids = input_decision_ids
      @input_data_ids = input_data_ids
    end

    def as_json
      {
        id:                        id,
        name:                      name,
        type_ref:                  type_ref,
        output_decision_ids:       output_decision_ids,
        encapsulated_decision_ids: encapsulated_decision_ids,
        input_decision_ids:        input_decision_ids,
        input_data_ids:            input_data_ids,
      }
    end

    # The service as a function of its parameters, for decisions in the
    # model that invoke it, and for calling it directly. If an argument
    # can't be converted to its parameter's type, the service isn't called:
    # its value is null.
    class Function
      attr_reader :names

      def initialize(service, definitions, functions)
        @service = service
        @definitions = definitions
        @functions = functions
        @names = definitions.parameter_names(service)
        @type_refs = definitions.parameter_type_refs(service)
      end

      def call(*args)
        return nil unless args.size == @names.size

        types = @functions[FEEL::TYPES]
        coerced = @type_refs.zip(args).map { |type_ref, value| types.coerce(value, type_ref) }
        return nil if coerced.zip(args).any? { |converted, value| converted.nil? && !value.nil? }

        result = @definitions.call_service(@service, Expression.scope(@functions, @names.zip(coerced).to_h))
        types.coerce(result, types.function_output(@service.type_ref))
      end

      def arity
        @names.size
      end

      def feel_signatures
        [@names]
      end

      def inspect
        "decision service #{@service.name}(#{@names.join(', ')})"
      end
      alias to_s inspect
    end
  end
end
