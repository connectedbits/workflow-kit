# frozen_string_literal: true

module DMN
  # A business knowledge model (DMN 1.5 section 6.3.9): a function, its
  # encapsulated logic, that decisions invoke by its name.
  class BusinessKnowledgeModel
    attr_reader :id, :name, :variable, :encapsulated_logic

    def self.from_json(json)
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

    # The function, a closure over the other functions of the model.
    def function(scope)
      encapsulated_logic&.value(scope)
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
    attr_reader :id, :name

    def self.from_json(json)
      json ||= {}
      new(id: json[:id], name: json[:name] || json.dig(:variable, :name))
    end

    def initialize(id:, name:)
      @id = id
      @name = name
    end

    def as_json
      { id: id, name: name }
    end
  end

  # A decision service (6.3.10): the output decisions, evaluated from the
  # input data and input decisions it takes as parameters, in that order
  # (10.4). Its value is the single output decision's, or a context of each
  # output decision's.
  class DecisionService
    attr_reader :id, :name, :output_decision_ids, :encapsulated_decision_ids, :input_decision_ids, :input_data_ids

    def self.from_json(json)
      json ||= {}
      ids = lambda do |plural, singular|
        Array.wrap(json[plural] || json[singular]).map { |ref| ref.is_a?(Hash) ? ref[:href].to_s.delete_prefix("#") : ref }
      end
      new(id: json[:id], name: json[:name],
          output_decision_ids: ids.call(:output_decision_ids, :output_decision),
          encapsulated_decision_ids: ids.call(:encapsulated_decision_ids, :encapsulated_decision),
          input_decision_ids: ids.call(:input_decision_ids, :input_decision),
          input_data_ids: ids.call(:input_data_ids, :input_data))
    end

    def initialize(id:, name:, output_decision_ids: [], encapsulated_decision_ids: [], input_decision_ids: [], input_data_ids: [])
      @id = id
      @name = name
      @output_decision_ids = output_decision_ids
      @encapsulated_decision_ids = encapsulated_decision_ids
      @input_decision_ids = input_decision_ids
      @input_data_ids = input_data_ids
    end

    def as_json
      {
        id:                        id,
        name:                      name,
        output_decision_ids:       output_decision_ids,
        encapsulated_decision_ids: encapsulated_decision_ids,
        input_decision_ids:        input_decision_ids,
        input_data_ids:            input_data_ids,
      }
    end

    # The service as a function of its parameters, for decisions in the
    # model that invoke it, and for calling it directly.
    class Function
      attr_reader :names

      def initialize(service, definitions, functions)
        @service = service
        @definitions = definitions
        @functions = functions
        @names = definitions.parameter_names(service)
      end

      def call(*args)
        return nil unless args.size == @names.size

        @definitions.call_service(@service, Expression.scope(@functions, @names.zip(args).to_h))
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
