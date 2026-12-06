# frozen_string_literal: true

module DMN
  # A decision service (6.3.10): the output decisions, evaluated from the
  # input data and input decisions it takes as parameters, in that order
  # (10.4). Its value is the single output decision's, or a context of each
  # output decision's. Its type, a function item definition, gives the
  # type of that value.
  class DecisionService
    attr_reader :id, :name, :type_ref, :output_decision_ids, :encapsulated_decision_ids, :input_decision_ids, :input_data_ids,
                :input_data_namespaces

    def self.from_json(json)
      json = DMN.symbolize(json)
      refs = lambda do |plural, singular|
        DMN.elements(json, plural, singular).map { |ref| ref.is_a?(Hash) ? InformationRequirement.parse_href(ref[:href].to_s) : [nil, ref] }
      end
      ids = ->(plural, singular) { refs.call(plural, singular).map(&:last) }
      input_data = refs.call(:input_data_ids, :input_data)
      new(id: json[:id], name: json[:name], type_ref: json[:type_ref] || json.dig(:variable, :type_ref),
          output_decision_ids: ids.call(:output_decision_ids, :output_decision),
          encapsulated_decision_ids: ids.call(:encapsulated_decision_ids, :encapsulated_decision),
          input_decision_ids: ids.call(:input_decision_ids, :input_decision),
          input_data_ids: input_data.map(&:last),
          input_data_namespaces: json[:input_data_namespaces] || input_data.map(&:first))
    end

    # `input_data_namespaces` gives, for each input data, the namespace of
    # the model it belongs to when that's an imported one, otherwise nil.
    def initialize(id:, name:, type_ref: nil, output_decision_ids: [], encapsulated_decision_ids: [], input_decision_ids: [], input_data_ids: [],
                   input_data_namespaces: [])
      @id = id
      @name = name
      @type_ref = type_ref
      @output_decision_ids = output_decision_ids
      @encapsulated_decision_ids = encapsulated_decision_ids
      @input_decision_ids = input_decision_ids
      @input_data_ids = input_data_ids
      @input_data_namespaces = input_data_namespaces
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
      }.merge(input_data_namespaces.any? ? { input_data_namespaces: input_data_namespaces } : {})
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
