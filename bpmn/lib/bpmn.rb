# frozen_string_literal: true

require "bpmn/version"

require "logger" # Required for Rails 7.0 and below compatibility, see https://github.com/rails/rails/commit/0f5e7a66143
require "active_support"
require "active_support/time"
require "active_support/core_ext/hash"
require "active_support/core_ext/enumerable"
require "active_support/core_ext/object/json"
require "active_model"

require "dmn"

require "bpmn/configuration"
require "bpmn/element"
require "bpmn/extensions"
require "bpmn/extension_elements"
require "bpmn/step"
require "bpmn/flow"
require "bpmn/cron"
require "bpmn/event_definition"
require "bpmn/event"
require "bpmn/gateway"
require "bpmn/task"
require "bpmn/process"
require "bpmn/definitions"

require "bpmn/message_buffer"
require "bpmn/context"
require "bpmn/execution/events"
require "bpmn/execution/timers"
require "bpmn/execution/conditions"
require "bpmn/execution/variables"
require "bpmn/execution/multi_instance"
require "bpmn/execution"
require "bpmn/execution_printer"

module BPMN
  # An XML boolean attribute, "true" or "false" (also "1" or "0", as XML
  # Schema allows, or a boolean from JSON); the default when it's absent
  # or anything else.
  def self.boolean(value, default:)
    case value.to_s.strip
    when "true", "1" then true
    when "false", "0" then false
    else default
    end
  end

  # An expression's value: FEEL after a leading "=", otherwise the text
  # itself, as Zeebe reads a static value. nil stays nil.
  def self.evaluate(expression, variables: {})
    return nil if expression.nil?
    return expression unless feel?(expression)

    DMN.evaluate(expression.delete_prefix("="), variables: variables)
  end

  def self.feel?(expression)
    expression.to_s.start_with?("=")
  end

  def self.config
    @config ||= Configuration.new
  end

  def self.configure
    yield(config)
  end

  #
  # Entry point for starting a process execution.
  #
  def self.new(sources = [])
    Context.new(sources)
  end

  #
  # Entry point for continuing a process execution.
  #
  def self.restore(sources = [], execution_state:)
    Context.new(sources).restore(execution_state)
  end

  #
  # Extract processes from a BMPN XML file.
  #
  def self.processes_from_xml(xml)
    Definitions.from_xml(xml)&.processes || []
  end

  #
  # Extract decisions from a DMN XML file.
  #
  def self.decisions_from_xml(xml)
    definitions = DMN.definitions_from_xml(xml)
    definitions.decisions
  end
end
