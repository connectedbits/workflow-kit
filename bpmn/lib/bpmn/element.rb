# frozen_string_literal: true

module BPMN
  class Element
    include Attributes

    attr_accessor :id, :name, :extension_elements

    def initialize(attributes = {})
      super(attributes.slice(:id, :name))

      @extension_elements = ExtensionElements.new(attributes[:extension_elements]) if attributes[:extension_elements]&.empty? == false
    end

    def inspect
      "#<#{self.class.name.gsub(/BPMN::/, "")} @id=#{id.inspect} @name=#{name.inspect}>"
    end
  end

  class Message < Element
    # The expression (or static text) that gives a catcher's correlation key
    # when it starts waiting, from `<zeebe:subscription correlationKey>`.
    def correlation_key
      extension_elements&.subscription&.correlation_key
    end
  end

  class Signal < Element
  end

  # A BPMN error: Zeebe throws and catches it by its errorCode.
  class Error < Element
    attr_accessor :error_code

    def initialize(attributes = {})
      super
      @error_code = attributes[:error_code]
    end

    # What throws it: its code, or its name when it has none.
    def thrown_as
      error_code.to_s.strip.empty? ? name : error_code
    end
  end

  # A BPMN escalation: Zeebe throws and catches it by its escalationCode.
  class Escalation < Element
    attr_accessor :escalation_code

    def initialize(attributes = {})
      super
      @escalation_code = attributes[:escalation_code]
    end

    def thrown_as
      escalation_code.to_s.strip.empty? ? name : escalation_code
    end
  end

  class ItemDefinition < Element
    attr_accessor :structure_ref

    def initialize(attributes = {})
      super(attributes)
      @structure_ref = attributes[:structure_ref]
    end
  end

  class Collaboration < Element
  end

  class LaneSet < Element
  end

  class Participant < Element
    attr_accessor :process_ref, :process

    def initialize(attributes = {})
      super(attributes.except(:process_ref))
    end
  end
end
