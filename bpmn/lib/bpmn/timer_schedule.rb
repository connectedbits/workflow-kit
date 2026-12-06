# frozen_string_literal: true

module BPMN
  # When each timer start event fires next, as Zeebe schedules them on
  # deployment. The schedule is the context's (see Context#start_with_timers),
  # kept between calls with its state (see Context#serialize_state).
  class TimerSchedule
    # `due_at` is nil once the timer is done. `definition` is its timer's
    # text: a changed timer is scheduled anew, as a new deployment is.
    Entry = Struct.new(:due_at, :cycles_left, :definition, keyword_init: true) do
      def as_json(*)
        { "due_at" => due_at&.utc&.iso8601(6), "cycles_left" => cycles_left, "definition" => definition }
      end
    end

    attr_reader :entries

    def initialize(entries = {})
      @entries = entries
    end

    def self.from_json(json)
      json = JSON.parse(json) if json.is_a?(String)
      new((json || {}).to_h do |key, attributes|
        due_at = attributes["due_at"] && Time.iso8601(attributes["due_at"])
        [key, Entry.new(due_at: due_at, cycles_left: attributes["cycles_left"], definition: attributes["definition"])]
      end)
    end

    def next_due_at
      entries.values.filter_map(&:due_at).min
    end

    def as_json(*)
      entries.transform_values(&:as_json)
    end
  end
end
