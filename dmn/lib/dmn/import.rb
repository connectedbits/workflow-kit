# frozen_string_literal: true

module DMN
  # An import of another DMN model (DMN 1.5 section 6.3.3), found by its
  # namespace among the models given to Definitions#import. Its elements
  # are named after the import, `myimport.Say Hello`, or by their own names
  # if the import has no name. Imports of other kinds, like XML Schema or
  # PMML, are ignored.
  class Import
    DMN_TYPE = %r{\Ahttps?://www\.omg\.org/spec/DMN/\d+/MODEL/?\z}

    attr_reader :name, :namespace, :import_type, :location_uri

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(name: json[:name].to_s, namespace: json[:namespace], import_type: json[:import_type], location_uri: json[:location_uri])
    end

    def initialize(name:, namespace:, import_type: nil, location_uri: nil)
      @name = name
      @namespace = namespace
      @import_type = import_type
      @location_uri = location_uri
    end

    # Whether its elements are named after it: it has a name, not blank.
    def named?
      !name.to_s.strip.empty?
    end

    def dmn?
      import_type.nil? || import_type.match?(DMN_TYPE)
    end

    def as_json
      { name: name, namespace: namespace, import_type: import_type, location_uri: location_uri }.compact
    end
  end
end
