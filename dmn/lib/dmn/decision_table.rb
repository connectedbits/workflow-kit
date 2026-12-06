# frozen_string_literal: true

module DMN
  class DecisionTable
    HIT_POLICIES = %i[unique any priority first collect rule_order output_order].freeze
    AGGREGATIONS = %i[sum count min max].freeze

    attr_reader :id, :hit_policy, :aggregation, :inputs, :outputs, :rules

    def self.from_json(json)
      json = DMN.symbolize(json)
      inputs = DMN.elements(json, :inputs, :input).map { |input| Input.from_json(input) }
      outputs = DMN.elements(json, :outputs, :output).map { |output| Output.from_json(output) }
      rules = DMN.elements(json, :rules, :rule).map { |rule| Rule.from_json(rule) }
      DecisionTable.new(id: json[:id], hit_policy: json[:hit_policy], aggregation: json[:aggregation], inputs: inputs, outputs: outputs, rules: rules)
    end

    # The hit policy and aggregation as in XML ("RULE ORDER", "SUM") or as
    # symbols (:rule_order, :sum).
    def initialize(id:, hit_policy:, inputs:, outputs:, rules:, aggregation: nil)
      @id = id
      @hit_policy = hit_policy.to_s.strip.empty? ? :unique : hit_policy.to_s.downcase.tr(" ", "_").to_sym
      raise ArgumentError, "unknown hit policy #{hit_policy.inspect}" unless HIT_POLICIES.include?(@hit_policy)

      @aggregation = aggregation.to_s.strip.empty? ? nil : aggregation.to_s.downcase.to_sym
      raise ArgumentError, "unknown aggregation #{aggregation.inspect}" unless @aggregation.nil? || AGGREGATIONS.include?(@aggregation)

      @inputs = inputs
      @outputs = outputs
      @rules = rules
    end

    # The outputs of the matching rules, combined by the hit policy (DMN 1.5
    # sections 8.2.11 and 10.3.2.10). Each rule's output is a hash of output
    # names to values. A single hit policy gives one hash, or nil when the
    # matches break the policy (two for UNIQUE, different outputs for ANY);
    # a multiple hit policy gives a list of them, or a hash of the single
    # output's aggregate for COLLECT with an aggregation. With no match, the
    # outputs' default output entries apply, if any.
    #
    # `default_output_name` names the output of a table with a single,
    # unnamed output (which DMN allows). It is positional, not a keyword, so
    # that variables can still be passed as keywords: evaluate(age: 21).
    def evaluate(variables = {}, default_output_name = nil)
      FEEL::Value.to_ruby(evaluate_feel(variables, default_output_name))
    end

    # As evaluate, with values as FEEL holds them (see
    # FEEL::LiteralExpression#evaluate_feel).
    def evaluate_feel(variables = {}, default_output_name = nil)
      input_values = inputs.map do |input|
        raise SyntaxError, "Input '#{input.label || input.id}' is missing an input expression but it is required" if input.input_expression.nil? || input.input_expression.text.to_s.strip.empty?

        input.input_expression.evaluate_feel(variables)
      end

      matches = rules.select { |rule| rule.evaluate(input_values, variables).all?(true) }
      return default_output(variables, default_output_name) if matches.empty?

      matches = matches.first(1) if hit_policy == :first
      results = matches.map { |rule| rule.output_value(outputs, variables, default_output_name: default_output_name) }
      combine(results, variables)
    end

    # The table's value as an expression (DMN 1.5 section 10.3.2.10): a
    # single output's value rather than a context of it, in a list for a
    # multiple hit policy.
    def value(scope)
      value_of(evaluate_feel(scope, "value"))
    end

    # The value from evaluate's result: see value.
    def value_of(result)
      single = ->(outputs) { outputs.is_a?(Hash) && self.outputs.one? ? outputs.values.first : outputs }
      result.is_a?(Array) ? result.map(&single) : single.call(result)
    end

    def as_json
      {
        id:          id,
        hit_policy:  hit_policy,
        aggregation: aggregation,
        inputs:      inputs.map(&:as_json),
        outputs:     outputs.map(&:as_json),
        rules:       rules.map(&:as_json),
      }
    end

    private

    def combine(results, variables)
      case hit_policy
      when :unique       then results.first if results.one?
      when :first        then results.first
      when :any          then results.first if results.uniq.one?
      when :priority     then by_priority(results, variables).first
      when :output_order then by_priority(results, variables)
      when :rule_order   then results
      when :collect      then aggregation ? aggregate(results) : results
      end
    end

    # Ordered by the outputs' lists of output values, left to right; a value
    # missing from a list comes last, and ties keep rule order.
    def by_priority(results, variables)
      lists = outputs.map { |output| output.allowed_values(variables) }
      results.each_with_index.sort_by do |result, index|
        ranks = outputs.zip(lists).filter_map do |output, list|
          next unless list

          list.index(output_value(result, output)) || list.size
        end
        [ranks, index]
      end.map(&:first)
    end

    # An output's value in a rule's result: by its name, which may be a path
    # (`a.b`), or the only value of a table with a single, unnamed output.
    def output_value(result, output)
      return result.values.first if output.name.to_s.strip.empty?

      result.dig(*output.name.split("."))
    end

    # COLLECT with an aggregation, for a table with a single output.
    def aggregate(results)
      raise EvaluationError, "Decision table #{id} aggregates more than one output" unless outputs.one?

      name = results.first.keys.first
      values = results.map { |result| result.values.first }
      function = { sum: "sum", count: "count", min: "min", max: "max" }.fetch(aggregation)
      { name => FEEL::Builtins.functions.fetch(function).call(values) }
    end

    def default_output(variables, default_output_name)
      return nil if outputs.none?(&:default_output_entry)

      outputs.each_with_index.to_h do |output, index|
        name = (output.name unless output.name.to_s.strip.empty?) || (default_output_name if outputs.one?) || index.to_s
        [name, output.default_output_entry&.evaluate_feel(variables)]
      end.with_indifferent_access
    end
  end
end
