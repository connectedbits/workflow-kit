# frozen_string_literal: true

module BPMN
  # Times, zones and durations for timers and messages, in plain Ruby: a
  # zone is a TZInfo zone, and a time a Ruby Time in one (Ruby keeps its
  # offset right across a change to summer time). They work as
  # ActiveSupport's did, which the engine used before.
  module Clock
    # A duration as timers add it: months and days on the wall clock, then
    # seconds elapsed.
    Span = Struct.new(:months, :days, :seconds) do
      def positive?
        [months, days, seconds].all? { |part| part >= 0 } && [months, days, seconds].any?(&:positive?)
      end
    end

    NUMBER = /[-+]?\d+(?:[.,]\d+)?/
    DURATION = /\A([-+])?P(?:(#{NUMBER})Y)?(?:(#{NUMBER})M)?(?:(#{NUMBER})W)?(?:(#{NUMBER})D)?(?:T(?:(#{NUMBER})H)?(?:(#{NUMBER})M)?(?:(#{NUMBER})S)?)?\z/

    module_function

    # The time now: ActiveSupport's Time.current, in the app's Time.zone,
    # when the app has it.
    def now
      FEEL.now
    end

    # The TZInfo zone for a name such as "Europe/Berlin" (with
    # ActiveSupport, also a Rails name such as "Eastern Time (US & Canada)"),
    # or for an ActiveSupport::TimeZone; nil for none.
    def zone(name)
      return name if name.is_a?(TZInfo::Timezone)
      return name.tzinfo if name.respond_to?(:tzinfo)

      TZInfo::Timezone.get(name.to_s)
    rescue TZInfo::InvalidTimezoneIdentifier
      ActiveSupport::TimeZone[name.to_s]&.tzinfo if defined?(ActiveSupport::TimeZone)
    end

    # A time on a zone's wall clock. One that a change to summer time skips
    # moves on an hour; one the change back repeats is the first. So
    # ActiveSupport's TimeZone#local has them.
    def local(zone, year, month, day, hour = 0, minute = 0, second = 0)
      wall = Time.utc(year, month, day, hour, minute, second)
      begin
        offset = zone.period_for_local(wall, true).utc_total_offset
      rescue TZInfo::PeriodNotFound
        wall += 3600
        retry
      end
      (wall - offset).getlocal(zone)
    end

    # The same instant in a zone.
    def in_zone(time, zone)
      Time.at(time.to_time.to_r).getlocal(zone)
    end

    # The TZInfo zone a time is in, if it's in one rather than at an offset.
    def zone_of(time)
      if defined?(ActiveSupport::TimeWithZone) && time.is_a?(ActiveSupport::TimeWithZone)
        time.time_zone.tzinfo
      elsif time.respond_to?(:zone) && time.zone.is_a?(TZInfo::Timezone)
        time.zone
      end
    end

    # A time plus a duration (see #span), as ActiveSupport adds one: months
    # and days on the wall clock of the time's zone or offset (the 31st of
    # January plus a month is the 28th or 29th of February), then the hours,
    # minutes and seconds as time elapsed.
    # A fraction of a day is time elapsed, as with ActiveSupport; months
    # must be whole.
    def add(time, duration)
      span = span(duration)
      raise ArgumentError, "#{duration.inspect}: a duration's years and months must be whole to add." unless span.months == span.months.to_i

      days = span.days.truncate
      zone = zone_of(time)
      time = zone ? in_zone(time, zone) : ruby_time(time)
      unless span.months.zero? && days.zero?
        date = (Date.new(time.year, time.month, time.day) >> span.months.to_i) + days
        time = on_date(time, date, zone)
      end
      time + span.seconds + (span.days - days) * 86_400
    end

    # A Time as it is, or a DateTime at its own offset (ActiveSupport
    # before 8 makes to_time local, as it does a UTC Time's).
    def ruby_time(time)
      case time
      when Time then time
      when DateTime then Time.at(time.to_time.to_r).getlocal((time.offset * 86_400).to_i)
      else time.to_time
      end
    end

    # The time of day of `time` on another date: on the wall clock of its
    # zone, of the machine's for a local Time, or at its offset.
    def on_date(time, date, zone)
      fields = [date.year, date.month, date.day, time.hour, time.min, time.sec + time.subsec]
      if zone then local(zone, *fields)
      elsif time.utc? then Time.utc(*fields)
      elsif time.zone.is_a?(String) then Time.local(*fields) # the machine's zone, which Ruby keeps
      else Time.new(*fields, time.utc_offset)
      end
    end

    # A duration as a Span: from ISO 8601 text (weeks, and years with days,
    # allowed, as Zeebe reads it), a FEEL duration, an
    # ActiveSupport::Duration or a number of seconds.
    def span(value)
      case value
      when Span then value
      when Numeric then Span.new(0, 0, value)
      when String then parse_span(value)
      when FEEL::Duration
        return Span.new(value.to_months, 0, 0) if value.years_months?

        seconds = value.to_seconds
        days = (seconds.abs / 86_400).floor * (seconds.negative? ? -1 : 1)
        Span.new(0, days, seconds - days * 86_400)
      else
        if defined?(ActiveSupport::Duration) && value.is_a?(ActiveSupport::Duration)
          parts = value.parts
          return Span.new(parts.fetch(:years, 0) * 12 + parts.fetch(:months, 0), parts.fetch(:weeks, 0) * 7 + parts.fetch(:days, 0),
                          parts.fetch(:hours, 0) * 3600 + parts.fetch(:minutes, 0) * 60 + parts.fetch(:seconds, 0))
        end
        raise ArgumentError, "#{value.inspect} is not a duration."
      end
    end

    def parse_span(text)
      match = DURATION.match(text.to_s.strip)
      raise ArgumentError, "#{text.inspect} is not an ISO 8601 duration." if match.nil? || match[2..].none? || text.to_s.strip.end_with?("T")

      sign = match[1] == "-" ? -1 : 1
      number = lambda do |index|
        value = match[index] ? Rational(match[index].tr(",", ".")) : 0
        value == value.to_i ? value.to_i : value
      end
      Span.new(sign * (number.(2) * 12 + number.(3)), sign * (number.(4) * 7 + number.(5)),
               sign * (number.(6) * 3600 + number.(7) * 60 + number.(8)))
    end

    # An ISO 8601 date and time, read as Zeebe reads one: its offset, or a
    # zone id after it in brackets (`2030-01-01T09:00:00+01:00[Europe/Berlin]`),
    # whose rules the time keeps when a duration is added to it. Without
    # either it is on the wall clock of `time_zone`.
    def parse_time(text, time_zone:)
      text = text.to_s.strip
      if (match = text.match(/\A(.+)\[([^\]]+)\]\z/))
        text, time_zone = match[1], match[2]
      end
      zone = zone(time_zone) or raise ArgumentError, "No time zone #{time_zone.inspect}."
      parts = Date._parse(text, false)
      raise ArgumentError, "#{text.inspect} is not a date and time." if parts.except(:zone, :offset).empty?

      # What it leaves out is today's, in the zone, as ActiveSupport fills it in.
      today = in_zone(now, zone)
      fields = [parts.fetch(:year, today.year), parts.fetch(:mon, today.month), parts.fetch(:mday, parts[:year] || parts[:mon] ? 1 : today.day),
                parts[:hour] || 0, parts[:min] || 0, (parts[:sec] || 0) + (parts[:sec_fraction] || 0)]
      parts[:offset] ? in_zone(Time.new(*fields, parts[:offset]), zone) : local(zone, *fields)
    end

    # A value as JSON data, written as ActiveSupport writes it, which saved
    # states were written in: a time in ISO 8601 to the millisecond, a date
    # as ISO 8601, a BigDecimal as text, keys as Strings. Anything else with
    # an as_json (FEEL's values, and with ActiveSupport anything) gives that.
    def as_json(value)
      case value
      when Hash               then value.to_h { |key, item| [key.to_s, as_json(item)] }
      when Array              then value.map { |item| as_json(item) }
      when nil, true, false, String, Integer then value
      when Float              then value.finite? ? value : nil
      when BigDecimal         then value.finite? ? value.to_s("F") : nil
      when Symbol             then value.to_s
      when Time, DateTime     then value.xmlschema(3)
      when Date               then value.iso8601
      else
        json = value.respond_to?(:as_json) ? value.as_json : value.to_s
        json.equal?(value) ? value.to_s : as_json(json) # a Rational's as_json, with ActiveSupport, is itself
      end
    end
  end
end
