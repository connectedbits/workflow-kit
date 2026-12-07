# frozen_string_literal: true

module BPMN
  # Raised for BPMN that breaks the spec in a way the engine can't run.
  class InvalidDefinitions < ArgumentError; end

  class Definitions
    include Attributes

    MODEL_ATTRIBUTES = %i[
      id name target_namespace exporter exporter_version execution_platform execution_platform_version
    ].freeze

    attr_accessor :id, :name, :target_namespace, :exporter, :exporter_version, :execution_platform, :execution_platform_version
    attr_reader :messages, :signals, :errors, :escalations, :item_definitions, :processes

    def self.from_xml(xml)
      hash = begin
        DMN::XmlParser.parse(xml)
      rescue DMN::SyntaxError => e
        raise InvalidDefinitions, e.message # XML that isn't well-formed
      end
      raise InvalidDefinitions, "Not BPMN: the XML's root is #{hash.keys.first}, not definitions." unless hash[:definitions].is_a?(Hash)

      check_unique_ids(hash[:definitions])
      DMN.wrap(hash[:definitions][:process]).each { |process| check_supported(process) if BPMN.boolean(process[:is_executable], default: false) }
      Definitions.new(hash[:definitions].except(:bpmn_diagram)).tap do |definitions|
        definitions.processes.each do |process|
          process.wire_references(definitions)
          check_conditions(process) if process.executable?
        end
      end
    end

    # Ids are XML IDs (xsd:ID in the BPMN schema), unique in the document, and
    # the engine finds elements and restores executions by them. The
    # diagram's own ids are left out, and those in extension elements, which
    # are other vendors' (an Adonis export's target ids): a clash there harms nothing.
    def self.check_unique_ids(definitions)
      duplicates = ids_in(definitions).tally.select { |_id, count| count > 1 }.keys
      raise InvalidDefinitions, "Duplicate id#{"s" if duplicates.size > 1} in BPMN: #{duplicates.join(", ")}." if duplicates.any?
    end
    def self.ids_in(node)
      case node
      when Hash  then [*(node[:id] if node[:id].is_a?(String)), *node.except(:bpmn_diagram, :extension_elements).values.flat_map { |value| ids_in(value) }]
      when Array then node.flat_map { |value| ids_in(value) }
      else            []
      end
    end

    # Elements the engine can't run, which in an executable process would
    # otherwise be passed over: the process would go on as if they weren't
    # there, or wait forever.
    UNSUPPORTED = {
      complex_gateway:               "a complex gateway",
      transaction:                   "a transaction",
      standard_loop_characteristics: "a standard loop",
      link_event_definition:         "a link event",
      cancel_event_definition:       "a cancel event",
    }.freeze

    def self.check_supported(process, scope = process)
      case scope
      when Hash
        scope.each do |key, value|
          if (what = UNSUPPORTED[key])
            owner = DMN.wrap(value).first
            where = owner.is_a?(Hash) && owner[:id] ? " (#{owner[:id]})" : ""
            raise InvalidDefinitions, "Process #{process[:id]} has #{what}#{where}, which the engine can't run."
          end
          check_supported(process, value) unless key == :extension_elements
        end
      when Array then scope.each { |item| check_supported(process, item) }
      end
    end

    # What can be checked of an executable process's expressions before it runs.
    def self.check_conditions(process)
      process.sequence_flows.each(&:check_condition)
      process.elements.values.grep(Event).each { |event| event.timer_event_definitions.each { |timer| timer.check(event) } }
      (process.sub_processes + process.ad_hoc_sub_processes).each { |sub_process| check_conditions(sub_process) }
    end
    private_class_method :check_unique_ids, :ids_in, :check_supported, :check_conditions

    def initialize(attributes = {})
      super(attributes.slice(*MODEL_ATTRIBUTES))

      @messages = DMN.wrap(attributes[:message]).map { |atts| Message.new(atts) }
      @signals = DMN.wrap(attributes[:signal]).map { |atts| Signal.new(atts) }
      @errors = DMN.wrap(attributes[:error]).map { |atts| Error.new(atts) }
      @escalations = DMN.wrap(attributes[:escalation]).map { |atts| Escalation.new(atts) }
      @item_definitions = DMN.wrap(attributes[:item_definition]).map { |atts| ItemDefinition.new(atts) }
      @processes = DMN.wrap(attributes[:process]).map { |atts| Process.new(atts) }
    end

    def message_by_id(id)
      messages.find { |message| message.id == id }
    end

    def signal_by_id(id)
      signals.find { |signal| signal.id == id }
    end

    def error_by_id(id)
      errors.find { |error| error.id == id }
    end

    def escalation_by_id(id)
      escalations.find { |escalation| escalation.id == id }
    end

    def process_by_id(id)
      processes.find { |process| process.id == id }
    end

    def item_definition_by_id(id)
      item_definitions.find { |item| item.id == id }
    end

    def inspect
      "#<BPMN::Definitions @id=#{id.inspect} @name=#{name.inspect} @messages=#{messages.inspect} @signals=#{signals.inspect} @errors=#{errors.inspect} @escalations=#{escalations.inspect} @item_definitions=#{item_definitions.inspect} @processes=#{processes.inspect}>"
    end
  end
end
