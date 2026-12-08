# frozen_string_literal: true

require "bpmn/version"

require "json"
require "securerandom"
require "time"
require "tzinfo"

require "dmn"

require "bpmn/clock"
require "bpmn/typed_json"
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
require "bpmn/migrations"
require "bpmn/synchronized"
require "bpmn/context"
require "bpmn/lint"
require "bpmn/execution/events"
require "bpmn/execution/timers"
require "bpmn/execution/conditions"
require "bpmn/execution/variables"
require "bpmn/execution/multi_instance"
require "bpmn/execution/status"
require "bpmn/execution"
require "bpmn/execution_printer"

module BPMN
  # Whether XML is a DMN model: its root `definitions` element is in a DMN
  # namespace (any version's), whether or not it has a diagram.
  def self.dmn?(xml)
    xml = xml.respond_to?(:read) ? xml.read.tap { xml.rewind if xml.respond_to?(:rewind) } : xml.to_s
    root = xml[/<(?:([\w.-]+):)?definitions\b[^>]*>/m] or return false
    prefix = Regexp.last_match(1)
    namespace = root[/\bxmlns#{":#{Regexp.escape(prefix)}" if prefix}\s*=\s*["']([^"']*)["']/, 1]
    namespace.to_s.match?(%r{/spec/DMN/}i)
  end

  # A value's own copy: its hashes, lists and strings new, so code given it
  # (a service) can't change the value it came from.
  def self.copy(value)
    case value
    when Hash   then value.to_h { |key, item| [key, copy(item)] }
    when Array  then value.map { |item| copy(item) }
    when String then value.frozen? ? value : value.dup
    else             value
    end
  end

  # An element as errors name it: "ServiceTask ChooseFortune".
  def self.element_name(element)
    "#{element.class.name.split("::").last} #{element.id}"
  end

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

    DMN.evaluate(expression.strip.delete_prefix("="), variables: variables)
  end

  # Whether text is FEEL: "=" and the expression. Space before the "=", as
  # in an XML element written over several lines, doesn't count, so what
  # loading checks as FEEL is what runs as FEEL.
  def self.feel?(expression)
    expression.to_s.strip.start_with?("=")
  end

  # The TZInfo zone for a name, such as "Europe/Berlin", or nil (see
  # Clock.zone).
  def self.time_zone(name)
    Clock.zone(name)
  end

  # An ISO 8601 date and time, read as Zeebe reads one: its offset, or a
  # zone id after it in brackets (`2030-01-01T09:00:00+01:00[Europe/Berlin]`),
  # whose rules the time keeps when a duration is added to it. Without
  # either it is in `time_zone`.
  def self.parse_time(text, time_zone: config.time_zone)
    Clock.parse_time(text, time_zone: time_zone)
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
  def self.new(sources = [], time_zone: nil, services: {})
    Context.new(sources, time_zone: time_zone, services: services)
  end

  #
  # Entry point for continuing a process execution.
  #
  def self.restore(sources = [], execution_state:, time_zone: nil, services: {})
    Context.new(sources, time_zone: time_zone, services: services).restore(execution_state)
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
