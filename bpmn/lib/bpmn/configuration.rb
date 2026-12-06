# frozen_string_literal: true

module BPMN
  class Configuration
    # The services that do service and send tasks' work, by task type (the
    # `zeebe:taskDefinition type`): each a callable, or a class whose
    # instances are, called with the variables the task sees and its
    # headers. What it returns completes the task: a Hash is merged into the
    # variables, anything else is stored under the task's id (or result
    # variable); nil leaves the task waiting for a signal. A context adds
    # its own (BPMN.new(sources, services:)).
    attr_accessor :services
    attr_accessor :listener
    # The time zone of cron expressions, and of dates and times written
    # without an offset: a zone name such as "Europe/Berlin". A context can
    # set its own (BPMN.new(sources, time_zone:)). UTC unless set.
    attr_accessor :time_zone

    def initialize
      @services = {}
      @time_zone = "UTC"
    end
  end
end
