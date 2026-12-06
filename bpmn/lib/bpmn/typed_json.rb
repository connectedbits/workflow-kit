# frozen_string_literal: true

module BPMN
  # Variables as a saved state holds them: JSON that keeps the types JSON has
  # no word for. Such a value is written as a tagged object, as
  # `{"$type" => "date", "value" => "2030-01-01"}`, and read back as itself.
  # A state saved before the tags, or written by hand, reads as plain JSON:
  # its dates stay the text they were written as.
  module TypedJSON
    TAG = "$type"

    module_function

    # A value as JSON data, its types tagged.
    def dump(value)
      case value
      when Hash
        dumped = value.to_h { |key, item| [key.to_s, dump(item)] }
        # A hash of its own with the tag's key is wrapped, so it reads back as a hash.
        dumped.key?(TAG) ? tagged("hash", dumped) : dumped
      when Array then value.map { |item| dump(item) }
      when nil, true, false, String, Integer then value
      when Symbol then value.to_s
      when Float then value.finite? ? value : tagged("float", value.to_s)
      when BigDecimal then tagged("decimal", value.to_s("F"))
      when Rational then tagged("rational", value.to_s)
      when Time then dump_time(value)
      when DateTime then tagged("datetime", value.iso8601(9))
      when Date then tagged("date", value.iso8601)
      when FEEL::DateAndTime then tagged("feel:date and time", value.to_s)
      when FEEL::TimeOfDay then tagged("feel:time", value.to_s)
      when FEEL::Duration then tagged("feel:duration", value.to_s)
      else
        if defined?(ActiveSupport::Duration) && value.is_a?(ActiveSupport::Duration)
          tagged("duration", value.iso8601)
        else
          Clock.as_json(value)
        end
      end
    end

    # JSON data as the values dump wrote: tagged ones become their types.
    def load(value)
      case value
      when Hash
        value.key?(TAG) ? load_tagged(value) : value.transform_values { |item| load(item) }
      when Array then value.map { |item| load(item) }
      else value
      end
    end

    def tagged(type, value)
      { TAG => type, "value" => value }
    end

    # A Time keeps its zone ID when it's in one, and a TimeWithZone stays one.
    def dump_time(time)
      tag = defined?(ActiveSupport::TimeWithZone) && time.is_a?(ActiveSupport::TimeWithZone) ? "time with zone" : "time"
      json = tagged(tag, time.iso8601(9))
      zone = Clock.zone_of(time)
      zone ? json.merge("zone" => zone.identifier) : json
    end

    def load_tagged(json)
      value = json["value"]
      case json[TAG]
      when "hash"               then value.transform_values { |item| load(item) }
      when "float"              then { "Infinity" => Float::INFINITY, "-Infinity" => -Float::INFINITY }.fetch(value, Float::NAN)
      when "decimal"            then BigDecimal(value)
      when "rational"           then Rational(value)
      when "date"               then Date.iso8601(value)
      when "datetime"           then DateTime.iso8601(value)
      when "time"               then load_time(value, json["zone"])
      when "time with zone"     then load_time_with_zone(value, json["zone"])
      when "feel:date and time" then FEEL::DateAndTime.parse(value)
      when "feel:time"          then FEEL::TimeOfDay.parse(value)
      when "feel:duration"      then FEEL::Duration.parse(value)
      when "duration"           then defined?(ActiveSupport::Duration) ? ActiveSupport::Duration.parse(value) : value
      else                           json.transform_values { |item| load(item) } # someone else's tag
      end
    end

    def load_time(text, zone_id)
      time = Time.iso8601(text)
      zone = zone_id && Clock.zone(zone_id)
      zone ? Clock.in_zone(time, zone) : time
    end

    # A TimeWithZone again where ActiveSupport is, else a Time in its zone.
    def load_time_with_zone(text, zone_id)
      if defined?(ActiveSupport::TimeZone) && (zone = ActiveSupport::TimeZone[zone_id.to_s])
        Time.iso8601(text).in_time_zone(zone)
      else
        load_time(text, zone_id)
      end
    end
  end
end
