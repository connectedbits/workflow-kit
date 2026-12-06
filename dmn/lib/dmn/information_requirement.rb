# frozen_string_literal: true

module DMN
  class InformationRequirement
    attr_reader :id, :required_input_id, :required_decision_id

    def self.from_json(json)
      # as_json writes the ids; XML has an href like "#decision_id".
      required_input_id = json[:required_input_id] || href_id(json.dig(:required_input, :href))
      required_decision_id = json[:required_decision_id] || href_id(json.dig(:required_decision, :href))
      InformationRequirement.new(id: json[:id], required_input_id: required_input_id, required_decision_id: required_decision_id)
    end

    # The id an href refers to: "#id", or "namespace#id" for an element of
    # the model by its namespace (DMN 1.5 section 12.3.2).
    def self.href_id(href)
      href&.split("#", 2)&.last
    end

    def initialize(id:, required_input_id:, required_decision_id:)
      @id = id
      @required_input_id = required_input_id
      @required_decision_id = required_decision_id
    end

    def as_json
      {
        id:                   id,
        required_decision_id: required_decision_id,
        required_input_id:    required_input_id,
      }
    end
  end
end
