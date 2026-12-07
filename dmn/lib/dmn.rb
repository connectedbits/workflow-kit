# frozen_string_literal: true

require_relative "dmn/version"

require "json"
require "set"

require "feel"


require "dmn/configuration"
require "dmn/xml_parser"

require "dmn/variable"
require "dmn/typed_function"
require "dmn/input"
require "dmn/output"
require "dmn/rule"
require "dmn/decision_table"
require "dmn/expression"
require "dmn/item_definition"
require "dmn/import"
require "dmn/business_knowledge_model"
require "dmn/input_data"
require "dmn/decision_service"
require "dmn/information_requirement"
require "dmn/decision"
require "dmn/definitions"


module DMN
  # A FEEL::SyntaxError, with where the text stops making sense.
  class SyntaxError < FEEL::SyntaxError; end
  class EvaluationError < StandardError; end

  def self.evaluate(expression_text, variables: {}, functions: {})
    FEEL.evaluate(expression_text, variables: variables, functions: functions)
  rescue FEEL::SyntaxError => e
    raise SyntaxError.from(e)
  end

  def self.test(input, unary_tests_text, variables: {}, functions: {})
    FEEL.test(input, unary_tests_text, variables: variables, functions: functions)
  rescue FEEL::SyntaxError => e
    raise SyntaxError.from(e)
  end

  # `imports` are the definitions of the models the definitions import, for
  # definitions given as XML or JSON (see Definitions#import).
  # `functions` are Ruby functions the decision's expressions can call, for
  # this call alone (see FEEL.evaluate).
  def self.decide(decision_id, definitions: nil, definitions_json: nil, definitions_xml: nil, variables: {}, imports: [], functions: {})
    # XML is a string or an IO; JSON a string or a hash. Blank ones are skipped.
    if definitions_xml && !definitions_xml.to_s.strip.empty?
      definitions = DMN::Definitions.from_xml(definitions_xml, imports: imports)
    elsif definitions_json.is_a?(String) ? !definitions_json.strip.empty? : !(definitions_json.nil? || definitions_json == {})
      definitions = DMN::Definitions.from_json(definitions_json, imports: imports)
    end
    definitions.evaluate(decision_id, variables: FEEL.with_functions(variables, functions))
  end

  def self.definitions_from_xml(xml, imports: [])
    DMN::Definitions.from_xml(xml, imports: imports)
  end

  def self.definitions_from_json(json, imports: [])
    DMN::Definitions.from_json(json, imports: imports)
  end

  # A hash with symbol keys, all the way down, as the from_json methods
  # read: one with string keys, as JSON.parse gives, is converted. Nested
  # hashes are converted along with it, so one whose keys are already
  # symbols is taken as it is. nil, for an element left out, is an empty
  # hash.
  def self.symbolize(json)
    return {} if json.nil?

    json.is_a?(Hash) && json.each_key.any?(String) ? deep_symbolize_keys(json) : json
  end

  # A plain hash with symbol keys (those that can be symbols), in nested
  # hashes too, also those in lists.
  def self.deep_symbolize_keys(value)
    case value
    when Hash
      value.each_with_object({}) do |(key, item), hash|
        hash[key.respond_to?(:to_sym) ? key.to_sym : key] = deep_symbolize_keys(item)
      end
    when Array then value.map { |item| deep_symbolize_keys(item) }
    else value
    end
  end

  # A hash whose names are Strings, as FEEL names are: a key given as a
  # Symbol becomes its String. Only the top level: FEEL finds a nested
  # context's entries by either.
  def self.named(hash)
    hash.to_h { |key, value| [key.is_a?(Symbol) ? key.to_s : key, value] }
  end

  # A value with every hash in it, in lists too, named by Strings (see
  # .named), as BPMN keeps variables.
  def self.deep_named(value)
    case (value = hash_from_params(value))
    when Hash  then value.to_h { |key, item| [key.is_a?(Symbol) ? key.to_s : key, deep_named(item)] }
    when Array then value.map { |item| deep_named(item) }
    else            value
    end
  end

  # Rails' ActionController::Parameters as a Hash: `to_h`, which raises for
  # parameters that weren't permitted, as strong parameters mean it to.
  # Anything else is itself. Rails isn't needed: it goes by `permitted?`.
  def self.hash_from_params(value)
    !value.is_a?(Hash) && value.respond_to?(:permitted?) && value.respond_to?(:to_h) ? value.to_h : value
  end

  # A list: nil is empty, a list is itself, and anything else (a hash, for
  # one XML element where several would be a list) is a list of one.
  def self.wrap(value)
    case value
    when nil   then []
    when Array then value
    else            [value]
    end
  end

  # The elements of a list in JSON, under its plural key (as as_json
  # writes) or its singular one (as XML gives a repeated element); one
  # element alone is a list of one.
  def self.elements(json, plural, singular)
    wrap(json[plural] || json[singular])
  end

  # Deprecated: nothing in DMN reads this configuration. FEEL evaluates every
  # expression, so its settings live in FEEL.config (functions, strict).
  def self.config
    warn_config_deprecated
    @config ||= Configuration.new
  end

  # Deprecated: see DMN.config.
  def self.configure
    warn_config_deprecated
    yield(@config ||= Configuration.new)
  end

  def self.warn_config_deprecated
    warn "DMN.config and DMN.configure are deprecated and have no effect; use FEEL.config instead.", uplevel: 2
  end
  private_class_method :warn_config_deprecated
end
