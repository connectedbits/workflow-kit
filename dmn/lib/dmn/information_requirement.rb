# frozen_string_literal: true

module DMN
  # A decision's requirement of another decision or of input data. The
  # namespace is the required element's model, when it's imported.
  class InformationRequirement
    attr_reader :id, :required_input_id, :required_decision_id, :required_input_namespace, :required_decision_namespace

    def self.from_json(json)
      json = DMN.symbolize(json)
      # as_json writes the ids; XML has an href like "#decision_id".
      input_namespace, input_id = parse_href(json.dig(:required_input, :href))
      decision_namespace, decision_id = parse_href(json.dig(:required_decision, :href))
      InformationRequirement.new(
        id:                          json[:id],
        required_input_id:           json[:required_input_id] || input_id,
        required_decision_id:        json[:required_decision_id] || decision_id,
        required_input_namespace:    json[:required_input_namespace] || input_namespace,
        required_decision_namespace: json[:required_decision_namespace] || decision_namespace,
      )
    end

    # The namespace and id an href refers to: "#id" in this model, or
    # "namespace#id" for an element of the model with that namespace, this
    # one or an imported one (DMN 1.5 section 12.3.2).
    def self.parse_href(href)
      return [nil, nil] if href.nil?

      namespace, id = href.include?("#") ? href.split("#", 2) : [nil, href]
      [(namespace unless namespace.nil? || namespace.strip.empty?), id]
    end

    def self.href_id(href)
      parse_href(href).last
    end

    def initialize(id:, required_input_id:, required_decision_id:, required_input_namespace: nil, required_decision_namespace: nil)
      @id = id
      @required_input_id = required_input_id
      @required_decision_id = required_decision_id
      @required_input_namespace = required_input_namespace
      @required_decision_namespace = required_decision_namespace
    end

    def as_json
      {
        id:                   id,
        required_decision_id: required_decision_id,
        required_input_id:    required_input_id,
      }.merge({ required_decision_namespace: required_decision_namespace, required_input_namespace: required_input_namespace }.compact)
    end
  end
end
