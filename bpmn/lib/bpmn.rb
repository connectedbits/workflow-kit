# frozen_string_literal: true

require "bpmn/version"

require "logger" # Required for Rails 7.0 and below compatibility, see https://github.com/rails/rails/commit/0f5e7a66143
require "active_support"
require "active_support/time"
require "active_support/core_ext/hash"
require "active_support/core_ext/enumerable"
require "active_support/core_ext/object/json"

require "dmn"

require "bpmn/configuration"
require "bpmn/attributes"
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
require "bpmn/timer_schedule"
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

  # The ActiveSupport::TimeZone for a name, such as "Europe/Berlin", or nil.
  def self.time_zone(name)
    name.is_a?(ActiveSupport::TimeZone) ? name : ActiveSupport::TimeZone[name.to_s]
  end

  # An ISO 8601 date and time, read as Zeebe reads one: its offset, or a
  # zone id after it in brackets (`2030-01-01T09:00:00+01:00[Europe/Berlin]`),
  # whose rules the time keeps when a duration is added to it. Without
  # either it is in `time_zone`.
  def self.parse_time(text, time_zone: config.time_zone)
    text = text.to_s.strip
    if (match = text.match(/\A(.+)\[([^\]]+)\]\z/))
      text, time_zone = match[1], match[2]
    end
    zone = self.time_zone(time_zone) or raise ArgumentError, "No time zone #{time_zone.inspect}."
    zone.parse(text) or raise ArgumentError, "#{text.inspect} is not a date and time."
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
  def self.new(sources = [], time_zone: nil)
    Context.new(sources, time_zone: time_zone)
  end

  #
  # Entry point for continuing a process execution.
  #
  def self.restore(sources = [], execution_state:, time_zone: nil)
    Context.new(sources, time_zone: time_zone).restore(execution_state)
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
