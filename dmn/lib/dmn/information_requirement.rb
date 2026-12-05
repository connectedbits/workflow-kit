# frozen_string_literal: true

module DMN
  class InformationRequirement
    attr_reader :id, :required_input_id, :required_decision_id

    def self.from_json(json)
      # as_json writes the ids; XML has an href like "#decision_id".
      required_input_id = json[:required_input_id] || json.dig(:required_input, :href)&.delete_prefix("#")
      required_decision_id = json[:required_decision_id] || json.dig(:required_decision, :href)&.delete_prefix("#")
      InformationRequirement.new(id: json[:id], required_input_id: required_input_id, required_decision_id: required_decision_id)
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
