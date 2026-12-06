# frozen_string_literal: true

module DMN
  # An input data element (6.3.11): a name for a value the caller supplies.
  class InputData
    attr_reader :id, :name, :type_ref

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(id: json[:id], name: json[:name] || json.dig(:variable, :name), type_ref: json[:type_ref] || json.dig(:variable, :type_ref))
    end

    def initialize(id:, name:, type_ref: nil)
      @id = id
      @name = name
      @type_ref = type_ref
    end

    def as_json
      { id: id, name: name, type_ref: type_ref }.compact
    end
  end
end
