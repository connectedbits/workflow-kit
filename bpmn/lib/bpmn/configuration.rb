# frozen_string_literal: true

module BPMN
  class Configuration
    attr_accessor :services, :listener
    # The time zone of cron expressions, and of dates and times written
    # without an offset: a zone name such as "Europe/Berlin". A context can
    # set its own (BPMN.new(sources, time_zone:)). UTC unless set.
    attr_accessor :time_zone

    def initialize
      @services = HashWithIndifferentAccess.new
      @time_zone = "UTC"
    end
  end
end
