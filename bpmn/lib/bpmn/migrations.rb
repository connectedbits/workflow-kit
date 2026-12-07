# frozen_string_literal: true

module BPMN
  # Takes back execution states saved by bpmn 2.x, so an app can roll back
  # from 2.x to 1.x and go on running the instances 2.x saved.
  #
  # 2.x marks its states with a "version" at the root (1.x saves none), adds
  # fields to an execution, and saves variables with their types tagged, as
  # `{"$type" => "date", "value" => "2030-01-02"}`. The downgrade gives back
  # the state 1.x itself would have saved: the tags become the plain JSON 1.x
  # wrote for those values, and what 1.x has no use for is left out.
  #
  # An instance that 1.x can't run as 2.x meant, as one with an incident, one
  # halfway through a multi-instance activity, or one waiting for a signal, is
  # refused with an ExecutionError naming the reason. Its saved state is left
  # as it was, for 2.x to take up again after a roll forward. What 1.x can't
  # run only matters where an execution is still active: an ended one is
  # history, and keeps what 1.x knows of it.
  #
  # Saved again by 1.x, a state has no version, so 2.x reads it as 1.x's and
  # upgrades it as such: it keeps 1.x's decision outputs from then on, as
  # 1.x ran it that way.
  #
  # The tests take back states saved by 2.x (test/fixtures/saved_by_2_x).
  # When 2.x changes what it saves, they need making again with the latest
  # 2.x (see generate.rb there), and this needs teaching what's new.
  module Migrations
    # The 2.x state version this takes back: 2.0's.
    DOWNGRADES_FROM = 2

    TAG = "$type"

    # What 1.x saves of an execution.
    KNOWN = %w[
      id step_id step_type attached_to_id status started_at ended_at variables
      tokens_in tokens_out start_event_id message_names error_names
      escalation_names timer_expires_at condition children
    ].freeze

    # What 2.x saves that 1.x can do without: a message catcher's correlation
    # key, as 1.x doesn't check keys, and a user task's evaluated assignment.
    DROPPED = %w[correlation_key user_task].freeze

    # Why 1.x can't run an active execution that has these.
    UNSUPPORTED = {
      "incident"                => "has an incident",
      "loop_counter"            => "is an instance of a multi-instance activity",
      "loop_items"              => "is a multi-instance activity",
      "signal_names"            => "waits for a signal",
      "timer_cycles_left"       => "has a repeating timer",
      "compensated"             => "has been compensated",
      "compensation_thrower_id" => "is compensating",
      "condition_disarmed"      => "is a conditional event",
    }.freeze

    module_function

    # The state saved by 2.x as 1.x would have saved it. Raises
    # ExecutionError for a version it doesn't know, or an instance 1.x can't
    # run.
    def downgrade(state)
      version = state["version"]
      unless version == DOWNGRADES_FROM
        raise ExecutionError, "The saved state is version #{version.inspect}, from a bpmn 2.x newer than this 1.x can take back (#{DOWNGRADES_FROM}): restore it with 2.x."
      end

      downgrade_execution(state.except("version", "legacy"))
    end

    def downgrade_execution(execution)
      type = execution["step_type"]
      unless type.nil? || type == "Process" || (BPMN.const_defined?(type, false) && BPMN.const_get(type, false) <= BPMN::Step)
        raise ExecutionError, refusal(execution, "is a kind of step 1.x doesn't have")
      end

      active = !execution.key?("ended_at")
      execution.each_with_object({}) do |(key, value), downgraded|
        if KNOWN.include?(key)
          downgraded[key] = case key
          when "variables" then plain(value)
          when "children"  then value.map { |child| downgrade_execution(child) }
          else value
          end
        elsif active && !DROPPED.include?(key)
          raise ExecutionError, refusal(execution, UNSUPPORTED.fetch(key) { "has #{key}, which 1.x doesn't know" })
        end
      end
    end

    def refusal(execution, reason)
      "Can't take back an instance saved by bpmn 2.x: #{execution["step_type"]} #{execution["step_id"].inspect} #{reason}. Restore it with 2.x."
    end

    # Variables as 1.x saved them: a tagged value as the JSON 1.x wrote for
    # the Ruby value it stands for.
    def plain(value)
      case value
      when Hash  then value.key?(TAG) ? untag(value) : value.transform_values { |item| plain(item) }
      when Array then value.map { |item| plain(item) }
      else value
      end
    end

    def untag(json)
      value = json["value"]
      case json[TAG]
      when "hash"               then value.transform_values { |item| plain(item) }
      when "float"              then nil # NaN or infinity, which 1.x saved as null
      when "decimal"            then saved(BigDecimal(value))
      when "rational"           then saved(Rational(value))
      when "date"               then saved(Date.iso8601(value))
      when "datetime"           then saved(DateTime.iso8601(value))
      when "time"               then saved(Time.iso8601(value))
      when "time with zone"     then saved(in_zone(Time.iso8601(value), json["zone"]))
      when "duration"           then saved(ActiveSupport::Duration.parse(value))
      when "feel:date and time" then saved(feel_date_and_time(value))
      when "feel:time"          then value # its text: 1.x's FEEL would have made it a Time today
      when "feel:duration"      then saved(ActiveSupport::Duration.parse(value))
      else                           json.transform_values { |item| plain(item) } # someone else's tag
      end
    end

    # A value as 1.x's to_json wrote it, and JSON read it back.
    def saved(value)
      JSON.parse([value].to_json).first
    end

    def in_zone(time, zone_id)
      zone = zone_id && ActiveSupport::TimeZone[zone_id]
      zone ? time.in_time_zone(zone) : time
    end

    # 2.x writes a FEEL date and time as FEEL does: with an offset, with "@"
    # and a zone ID, or local, which 1.x's FEEL read as UTC (DateTime.parse).
    def feel_date_and_time(text)
      local, zone_id = text.split("@", 2)
      zone = zone_id && ActiveSupport::TimeZone[zone_id]
      zone ? zone.parse(local) : DateTime.parse(text)
    end
  end
end
