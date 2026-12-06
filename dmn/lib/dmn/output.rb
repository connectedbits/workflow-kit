# frozen_string_literal: true

module DMN
  class Output
    attr_reader :id, :label, :name, :type_ref, :output_values, :default_output_entry

    # `output_values` and `default_output_entry` are expressions: the list of
    # values the output may take, in decreasing priority (`"high", "low"`),
    # and the output when no rule matches.
    def self.from_json(json)
      json = DMN.symbolize(json)
      output_values = FEEL::UnaryTests.from_json(json[:output_values]) if json[:output_values]
      default_output_entry = FEEL::LiteralExpression.from_json(json[:default_output_entry]) if json[:default_output_entry]
      Output.new(id: json[:id], label: json[:label], name: json[:name], type_ref: json[:type_ref],
                 output_values: output_values, default_output_entry: default_output_entry)
    end

    def initialize(id:, label:, name:, type_ref:, output_values: nil, default_output_entry: nil)
      @id = id
      @label = label
      @name = name
      @type_ref = type_ref
      @output_values = output_values
      @default_output_entry = default_output_entry
    end

    # The output values as a list, for the PRIORITY and OUTPUT ORDER hit
    # policies, or nil when there are none.
    def allowed_values(variables = {})
      return nil if output_values.nil? || output_values.text.to_s.strip.empty?

      DMN.wrap(FEEL::LiteralExpression.new(text: "[#{output_values.text}]").evaluate_feel(variables))
    end

    def as_json
      {
        id:                   id,
        label:                label,
        name:                 name,
        type_ref:             type_ref,
        output_values:        output_values&.as_json,
        default_output_entry: default_output_entry&.as_json,
      }
    end
  end
end
