# frozen_string_literal: true

module DMN
  # A decision service (6.3.10): the output decisions, evaluated from the
  # input data and input decisions it takes as parameters, in that order
  # (10.4). Its value is the single output decision's, or a context of each
  # output decision's. Its type, a function item definition, gives the
  # type of that value.
  class DecisionService
    attr_reader :id, :name, :type_ref, :output_decision_ids, :encapsulated_decision_ids, :input_decision_ids, :input_data_ids

    def self.from_json(json)
      json = DMN.symbolize(json)
      ids = lambda do |plural, singular|
        DMN.elements(json, plural, singular).map { |ref| ref.is_a?(Hash) ? InformationRequirement.href_id(ref[:href].to_s) : ref }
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
    class Function < TypedFunction
      def initialize(service, definitions, functions)
        super(definitions.parameter_names(service), definitions.parameter_type_refs(service), service.type_ref, functions[FEEL::TYPES])
        @service = service
        @definitions = definitions
        @functions = functions
      end

      private

      def evaluate(arguments)
        @definitions.call_service(@service, Expression.scope(@functions, arguments))
      end

      def label
        "decision service #{@service.name}"
      end
    end
  end
end
