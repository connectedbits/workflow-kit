# frozen_string_literal: true

module DMN
  class Decision
    attr_reader :id, :name, :expression, :variable, :information_requirements

    def self.from_json(json)
      json = DMN.symbolize(json)
      information_requirements = json[:information_requirements] || json[:information_requirement]
      information_requirements = DMN.wrap(information_requirements).map { |ir| InformationRequirement.from_json(ir) } if information_requirements
      variable = Variable.from_json(json[:variable]) if json[:variable]
      Decision.new(id: json[:id], name: json[:name], expression: Expression.from_json(json), variable: variable,
                   information_requirements: information_requirements)
    end

    # The decision logic is any expression; `decision_table` and
    # `literal_expression` are the earlier way to give one of those.
    def initialize(id:, name:, variable:, information_requirements:, expression: nil, decision_table: nil, literal_expression: nil)
      @id = id
      @name = name
      @expression = expression || decision_table || literal_expression
      @variable = variable
      @information_requirements = information_requirements
    end

    def decision_table
      expression if expression.is_a?(DecisionTable)
    end

    def literal_expression
      expression if expression.is_a?(FEEL::LiteralExpression)
    end

    # A decision table's outputs, as a hash of output names to values (a list
    # of them for a multiple hit policy); otherwise the value under the
    # decision's variable name.
    def evaluate(variables = {})
      FEEL::Value.to_ruby(evaluate_feel(variables))
    end

    # As evaluate, with values as FEEL holds them. Unless the logic is a
    # decision table, the value is converted to the variable's type.
    def evaluate_feel(variables = {})
      case expression
      when nil then nil
      # A table's single output may be unnamed: its value is the decision's.
      when DecisionTable then expression.evaluate_feel(variables, variable&.name || name)
      else
        result = Expression.coerce(Expression.value(expression, variables), variable&.type_ref, variables)
        variable ? { variable.name => result } : result
      end
    end

    # The decision's value from evaluate_feel's result: the value under its
    # variable name, or a decision table's single output rather than a hash
    # of it (DMN 1.5 section 10.3.2.10).
    def value_of(result)
      return expression.value_of(result) if expression.is_a?(DecisionTable)

      variable && result.is_a?(Hash) ? result[variable.name] : result
    end

    # The name the decision's value goes by in the decisions that require it.
    def variable_name
      own = variable&.name
      own.to_s.strip.empty? ? name : own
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
      }.merge(decision_table || literal_expression ? {} : Expression.as_json(expression).to_h)
    end
  end
end
