# frozen_string_literal: true

module DMN
  # A business knowledge model (DMN 1.5 section 6.3.9): a function, its
  # encapsulated logic, that decisions invoke by its name.
  class BusinessKnowledgeModel
    attr_reader :id, :name, :variable, :encapsulated_logic

    def self.from_json(json)
      json = DMN.symbolize(json)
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
end
