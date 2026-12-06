# frozen_string_literal: true

module DMN
  class Definitions
    attr_reader :id, :name, :namespace, :exporter, :exporter_version, :execution_platform, :execution_platform_version
    attr_reader :decisions

    def self.from_xml(xml)
      # Our own parser: XmlHasher.configure changes the settings of every
      # XmlHasher user, and has no effect after XmlHasher's first parse.
      json = XmlHasher::Parser.new(snakecase: true, ignore_namespaces: true, string_keys: false).parse(xml)
      Definitions.from_json(json[:definitions])
    end

    # Takes a parsed hash, not a JSON string. Reads both the shape as_json
    # writes (e.g. `decisions:`) and the one from_xml passes in (XmlHasher's
    # output inside `definitions:`, e.g. `decision:`), with string or symbol keys.
    def self.from_json(json)
      json = json.deep_symbolize_keys
      decisions = Array.wrap(json[:decisions] || json[:decision]).map { |decision| Decision.from_json(decision) }
      Definitions.new(id: json[:id], name: json[:name], namespace: json[:namespace], exporter: json[:exporter], exporter_version: json[:exporter_version], execution_platform: json[:execution_platform], execution_platform_version: json[:execution_platform_version], decisions: decisions)
    end

    def initialize(id:, name:, namespace:, exporter:, exporter_version:, execution_platform:, execution_platform_version:, decisions:)
      @id = id
      @name = name
      @namespace = namespace
      @exporter = exporter
      @exporter_version = exporter_version
      @execution_platform = execution_platform
      @execution_platform_version = execution_platform_version
      @decisions = decisions
    end

    # The results of required decisions are added to a copy of the variables,
    # so the caller's hash is left as it was.
    def evaluate(decision_id, variables: {}, already_evaluated_decisions: {})
      evaluate_with_requirements(decision_id, variables.dup, already_evaluated_decisions)
    end

    def as_json
      {
        id:                         id,
        name:                       name,
        namespace:                  namespace,
        exporter:                   exporter,
        exporter_version:           exporter_version,
        execution_platform:         execution_platform,
        execution_platform_version: execution_platform_version,
        decisions:                  decisions.map(&:as_json),
      }
    end

    private

    # Evaluates the required decisions first, adding their results to
    # `variables`, which is shared across the recursion.
    def evaluate_with_requirements(decision_id, variables, already_evaluated_decisions)
      decision = decisions.find { |d| d.id == decision_id }
      raise EvaluationError, "Decision #{decision_id} not found" unless decision

      decision.required_decision_ids&.each do |required_decision_id|
        next if already_evaluated_decisions[required_decision_id]
        next if decisions.find { |d| d.id == required_decision_id }.nil?

        result = evaluate_with_requirements(required_decision_id, variables, already_evaluated_decisions)

        variables.merge!(result) if result.is_a?(Hash)

        already_evaluated_decisions[required_decision_id] = true
      end

      decision.evaluate(variables)
    end
  end
end
