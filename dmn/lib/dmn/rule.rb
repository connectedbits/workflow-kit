# frozen_string_literal: true

module DMN
  class Rule
    attr_accessor :id, :input_entries, :output_entries, :description

    def self.from_json(json)
      json = DMN.symbolize(json)
      input_entries = DMN.elements(json, :input_entries, :input_entry).map { |input_entry| FEEL::UnaryTests.from_json(input_entry) }
      output_entries = DMN.elements(json, :output_entries, :output_entry).map { |output_entry| FEEL::LiteralExpression.from_json(output_entry) }
      Rule.new(id: json[:id], input_entries: input_entries, output_entries: output_entries, description: json[:description])
    end

    def initialize(id:, input_entries:, output_entries:, description: nil)
      @id = id
      @input_entries = input_entries
      @output_entries = output_entries
      @description = description
    end

    # Whether every input entry is true for its input's value. Stops at the
    # first that isn't, so the cells after it aren't evaluated.
    def matches?(input_values = [], variables = {})
      input_entries.each_with_index.all? do |input_entry, index|
        located("input #{index + 1}") { input_entry.test(input_values[index], variables) } == true
      end
    end

    def as_json
      {
        id:             id,
        input_entries:  input_entries.map(&:as_json),
        output_entries: output_entries.map(&:as_json),
        description:    description,
      }
    end

    def output_value(outputs, variables, default_output_name: nil)
      {}.tap do |ov|
        output_entries.each_with_index do |output_entry, index|
          # An empty cell gives no output; one that isn't FEEL raises, where it
          # was passed over and the rule matched with nothing.
          next if output_entry.blank?

          val = located("output #{index + 1}") { output_entry.evaluate_feel(variables) }
          nested_hash_value(ov, output_name(outputs, index, default_output_name), val)
        end
      end
    end

    private

    # A cell's syntax error, named by its rule and column.
    def located(cell)
      yield
    rescue FEEL::SyntaxError => e
      raise e.class, "Rule #{id.inspect}, #{cell}: #{e.message}"
    end

    # Only a table's single output may be unnamed: it takes the decision's name.
    def output_name(outputs, index, default_output_name)
      name = outputs[index]&.name
      return name unless name.to_s.strip.empty?
      return default_output_name if outputs.size == 1 && !default_output_name.to_s.strip.empty?

      raise EvaluationError, "Output #{index + 1} of rule #{id.inspect} has no name; only a decision table with a single output may leave it unnamed"
    end

    def nested_hash_value(hash, key_string, value)
      keys = key_string.split(".")
      current = hash
      keys[0...-1].each do |key|
        current[key] ||= {}
        raise EvaluationError, "Output #{key_string.inspect} of rule #{id.inspect} nests in #{key.inspect}, another output's value" unless current[key].is_a?(Hash)

        current = current[key]
      end
      current[keys.last] = value
      hash
    end
  end
end
