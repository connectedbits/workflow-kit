# frozen_string_literal: true

module DMN
  class Decision
    attr_reader :id, :name, :decision_table, :variable, :literal_expression, :information_requirements

    def self.from_json(json)
      information_requirements = json[:information_requirements] || json[:information_requirement]
      information_requirements = Array.wrap(information_requirements).map { |ir| InformationRequirement.from_json(ir) } if information_requirements
      decision_table = DecisionTable.from_json(json[:decision_table]) if json[:decision_table]
      literal_expression = FEEL::LiteralExpression.from_json(json[:literal_expression]) if json[:literal_expression]
      variable = Variable.from_json(json[:variable]) if json[:variable]
      Decision.new(id: json[:id], name: json[:name], decision_table: decision_table, variable: variable, literal_expression: literal_expression, information_requirements: information_requirements)
    end

    def initialize(id:, name:, decision_table:, variable:, literal_expression:, information_requirements:)
      @id = id
      @name = name
      @decision_table = decision_table
      @variable = variable
      @literal_expression = literal_expression
      @information_requirements = information_requirements
    end

    def evaluate(variables = {})
      # A nil check, not `present?`: LiteralExpression#present? means "has text",
      # and a blank expression should raise rather than be skipped.
      if !literal_expression.nil?
        result = literal_expression.evaluate(variables)
        variable.present? ? { variable.name => result } : result
      elsif decision_table.present?
        # A table's single output may be unnamed: its value is the decision's.
        decision_table.evaluate(variables, variable&.name || name)
      end
    end

    def required_decision_ids
      information_requirements&.map(&:required_decision_id)
    end

    def as_json
      {
        id:                       id,
        name:                     name,
        decision_table:           decision_table&.as_json,
        variable:                 variable&.as_json,
        literal_expression:       literal_expression&.as_json,
        information_requirements: information_requirements&.map(&:as_json),
      }
    end
  end
end
