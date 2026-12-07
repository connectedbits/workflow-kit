# frozen_string_literal: true

require "tzinfo"

module FEEL
  # FEEL's temporal values (DMN 1.5 sections 10.3.2.3.4 to 10.3.2.3.8). A
  # date is a Ruby Date; the rest are FEEL's own, because Ruby can't hold a
  # time of day without a date, a date and time with a zone ID or with no
  # offset at all ("local"), or the two kinds of duration.
  module Temporal
    EPOCH = Date.new(1970, 1, 1)
    DATE = /(-?\d{4,})-(\d{2})-(\d{2})/
    TIME = /(\d{2}):(\d{2}):(\d{2}(?:\.\d+)?)(?:([zZ])|([+-]\d{2}:\d{2})|@([^\s@]+))?/

    module_function

    # "2018-12-08" as a Date, or nil.
    def parse_date(text)
      match = /\A#{DATE}\z/o.match(text) or return nil
      date(match[1], match[2], match[3])
    end

    def date(year, month, day)
      return nil if year.to_s.match?(/\A-?0\d{4,}/) # more than 4 digits, with a leading zero

      year, month, day = year.to_i, month.to_i, day.to_i
      # Date.valid_date? would count a negative month or day from the end.
      return nil unless year.abs <= 999_999_999 && month.positive? && day.positive?

      Date.valid_date?(year, month, day) ? Date.new(year, month, day) : nil
    end

    # A date as FEEL writes it: at least 4 digits for the year.
    def date_text(date)
      format("%s%04d-%02d-%02d", date.year.negative? ? "-" : "", date.year.abs, date.month, date.day)
    end

    # The value of an `@"..."` literal: a date, time, date and time or
    # duration, by its form (DMN 1.5 grammar rule 65).
    def parse_at(text)
      if text.match?(/\A-?P/) then Duration.parse(text)
      elsif text.include?("T") then DateAndTime.parse(text)
      elsif text.include?(":") then TimeOfDay.parse(text)
      else parse_date(text)
      end
    end

    # The zone, if it is an IANA zone ID.
    def zone(id)
      TZInfo::Timezone.get(id)
    rescue TZInfo::InvalidTimezoneIdentifier
      nil
    end

    # The zone's offset in seconds at a local date and time of day. In an
    # hour the change back to winter time repeats, the first; a time the
    # change to summer time skips is moved on by the hours skipped, as
    # ActiveSupport's TimeZone#local moves it, so the offset given is the
    # one before the change.
    def zone_offset(id, date, seconds)
      zone = zone(id) or return 0
      local = Time.utc(date.year, date.month, date.day) + seconds.to_r
      moved = 0
      begin
        zone.period_for_local(local + moved, true).utc_total_offset - moved
      rescue TZInfo::PeriodNotFound
        moved += 3600
        retry if moved <= 86_400
        zone.current_period.utc_total_offset
      end
    end

    # The zone's offset in seconds at an instant, in seconds since the epoch.
    def zone_offset_at(id, instant)
      zone = zone(id) or return 0
      zone.period_for_utc(Time.at(instant.to_r).utc).utc_total_offset
    rescue StandardError
      zone.current_period.utc_total_offset
    end

    def offset_text(offset)
      return "Z" if offset.zero?

      hours, rest = offset.abs.divmod(3600)
      minutes, seconds = rest.divmod(60)
      text = format("%s%02d:%02d", offset.negative? ? "-" : "+", hours, minutes)
      seconds.zero? ? text : format("%s:%02d", text, seconds)
    end

    def seconds_text(seconds)
      whole = seconds.to_i
      fraction = seconds - whole
      text = format("%02d", whole)
      fraction.zero? ? text : text + Number.to_text(fraction).delete_prefix("0")
    end

    # The whole months from one date (or date and time) to another, by
    # their dates: a month that isn't complete by the day doesn't count.
    # The TCK ignores the time of day (1121-feel-years-and-months-duration-
    # function, cases 024 and 034).
    def months_between(from, to)
      months = (to.year * 12 + to.month) - (from.year * 12 + from.month)
      if months.positive? && to.day < from.day then months - 1
      elsif months.negative? && to.day > from.day then months + 1
      else months
      end
    end

    # The date the months after a date, on the same day, or the month's last
    # if it has no such day: January 31 and a month is February 28 or 29.
    # DMN 1.5 Table 57 builds the date with date(year, month, day), which
    # would be null, but section 9.4, "equally normative", gives XPath's
    # op:add-yearMonthDuration-to-date, which takes the last day, as
    # Camunda's FEEL does (Java's LocalDate#plus) and BPMN's timers do.
    def add_months(date, months)
      total = (date.year * 12) + date.month - 1 + months
      year, month = total.div(12), (total % 12) + 1
      return nil unless year.abs <= 999_999_999

      last = Date.valid_date?(year, month, 31) ? 31 : (28..30).reverse_each.find { |day| Date.valid_date?(year, month, day) }
      date(year, month, [date.day, last].min)
    end
  end

  # A time of day, with an offset, a zone ID, or neither (local).
  class TimeOfDay
    include Comparable

    attr_reader :hour, :minute, :second, :offset, :zone

    def self.parse(text)
      match = /\A#{Temporal::TIME}\z/o.match(text) or return nil
      build(match[1].to_i, match[2].to_i, Number.result(BigDecimal(match[3])), match[4], match[5], match[6])
    end

    # From the parts of a time string, or nil if they're out of range.
    # 24:00:00 is the midnight that ends the day (XML Schema Part 2).
    def self.build(hour, minute, second, utc, offset_text, zone)
      hour = 0 if hour == 24 && minute.zero? && second.zero?
      return nil unless hour < 24 && minute < 60 && second < 60

      offset = if utc then 0
      elsif offset_text
        sign = offset_text.start_with?("-") ? -1 : 1
        hours, minutes = offset_text[1..].split(":").map(&:to_i)
        return nil unless minutes < 60 && (hours * 60 + minutes) <= 14 * 60

        sign * (hours * 3600 + minutes * 60)
      end
      return nil if zone && !Temporal.zone(zone)

      new(hour, minute, second, offset, zone)
    end

    # A time of day from seconds since midnight, wrapping around a day.
    def self.from_seconds(seconds, offset = nil, zone = nil)
      seconds = Number.result(Number.decimal(seconds) % 86_400)
      hour, rest = seconds.divmod(3600)
      minute, second = rest.divmod(60)
      new(hour.to_i, minute.to_i, Number.result(second), offset, zone)
    end

    def initialize(hour, minute, second, offset = nil, zone = nil)
      @hour = hour
      @minute = minute
      @second = second
      @offset = offset
      @zone = zone
      freeze
    end

    def seconds
      Number.add(@hour * 3600 + @minute * 60, @second)
    end

    def local?
      @offset.nil? && @zone.nil?
    end

    # The offset in seconds, for a zone ID on 1970-01-01, since a time of
    # day has no date of its own.
    def utc_offset
      @offset || (@zone && Temporal.zone_offset(@zone, Temporal::EPOCH, seconds)) || 0
    end

    # Seconds since midnight UTC, or local seconds for a local time.
    def comparable_seconds
      local? ? seconds : Number.subtract(seconds, utc_offset)
    end

    def plus(duration)
      TimeOfDay.from_seconds(Number.add(seconds, duration.value), @offset, @zone)
    end

    # The days and time duration from other to self; nil if only one has
    # an offset or zone.
    def minus(other)
      return nil unless local? == other.local?

      Duration.days_time(Number.subtract(comparable_seconds, other.comparable_seconds))
    end

    # A local time takes the other's offset (DMN 1.5 Table 54).
    def <=>(other)
      return nil unless other.is_a?(TimeOfDay)
      return seconds <=> other.seconds unless local? == other.local?

      comparable_seconds <=> other.comparable_seconds
    end

    def ==(other)
      (self <=> other)&.zero? || false
    end

    # The same parts, offset and zone: FEEL's `is`.
    def same?(other)
      other.is_a?(TimeOfDay) && parts == other.parts
    end

    def eql?(other)
      same?(other)
    end

    def hash
      parts.hash
    end

    def time_offset
      @offset && Duration.days_time(@offset)
    end

    def to_s
      text = format("%02d:%02d:%s", @hour, @minute, Temporal.seconds_text(@second))
      if @zone then "#{text}@#{@zone}"
      elsif @offset then text + Temporal.offset_text(@offset)
      else text
      end
    end
    alias inspect to_s

    def as_json(*)
      to_s
    end

    protected

    def parts
      [@hour, @minute, @second, @offset, @zone]
    end
  end

  # A date and time: a Date and a TimeOfDay, which holds the offset or zone.
  class DateAndTime
    include Comparable

    attr_reader :date, :time

    # A date as a date and time at UTC midnight, as DMN 1.5 has a date
    # count where one is wanted (section 10.3.2.3.5, Table 57).
    def self.utc_midnight(date)
      new(date, TimeOfDay.new(0, 0, 0, 0))
    end

    def self.parse(text)
      match = /\A#{Temporal::DATE}(?:T#{Temporal::TIME})?\z/o.match(text) or return nil
      date = Temporal.date(match[1], match[2], match[3]) or return nil
      return new(date, TimeOfDay.new(0, 0, 0)) unless match[4]

      time = TimeOfDay.build(match[4].to_i, match[5].to_i, Number.result(BigDecimal(match[6])), match[7], match[8], match[9])
      return nil unless time

      new(match[4] == "24" ? date + 1 : date, time)
    end

    def self.from_ruby(value)
      # At its own offset: ActiveSupport before 8 makes DateTime#to_time local.
      value = value.to_time.getlocal((value.offset * 86_400).to_i) if value.is_a?(::DateTime)
      second = Number.result(value.sec + Number.decimal(value.subsec))
      zone = zone_id(value)
      time = TimeOfDay.new(value.hour, value.min, second, zone ? nil : value.utc_offset, zone)
      new(Date.new(value.year, value.month, value.day), time)
    end

    # The zone ID of a Time in a zone: a TimeWithZone's, or a TZInfo zone's
    # (see #to_time). Nil for one at an offset.
    def self.zone_id(time)
      if defined?(ActiveSupport::TimeWithZone) && time.is_a?(ActiveSupport::TimeWithZone)
        time.time_zone.tzinfo.name
      elsif time.zone.respond_to?(:identifier)
        time.zone.identifier
      end
    end
    private_class_method :zone_id

    # From local seconds since the epoch, with the offset and zone given.
    def self.from_local_seconds(seconds, offset = nil, zone = nil)
      days, rest = Number.decimal(seconds).divmod(86_400)
      new(Temporal::EPOCH + days.to_i, TimeOfDay.from_seconds(rest, offset, zone))
    end

    def initialize(date, time)
      @date = date
      @time = time
      freeze
    end

    %i[year month day].each { |part| define_method(part) { @date.public_send(part) } }
    %i[hour minute second offset zone local?].each { |part| define_method(part) { @time.public_send(part) } }

    def local_seconds
      Number.add((@date - Temporal::EPOCH).to_i * 86_400, @time.seconds)
    end

    def utc_offset
      offset || (zone ? Temporal.zone_offset(zone, @date, @time.seconds) : 0)
    end

    # Seconds since the epoch, or local seconds for a local date and time.
    def instant
      local? ? local_seconds : Number.subtract(local_seconds, utc_offset)
    end

    def plus(duration)
      if duration.years_months?
        date = Temporal.add_months(@date, duration.value)
        date && DateAndTime.new(date, @time)
      elsif zone
        instant = Number.add(self.instant, duration.value)
        local = Number.add(instant, Temporal.zone_offset_at(zone, instant))
        DateAndTime.from_local_seconds(local, nil, zone)
      else
        DateAndTime.from_local_seconds(Number.add(local_seconds, duration.value), offset)
      end
    end

    # The days and time duration from other to self; nil if only one has
    # an offset or zone.
    def minus(other)
      return nil unless local? == other.local?

      Duration.days_time(Number.subtract(instant, other.instant))
    end

    # A local date and time takes the other's offset (DMN 1.5 Table 54).
    def <=>(other)
      return nil unless other.is_a?(DateAndTime)
      return local_seconds <=> other.local_seconds unless local? == other.local?

      instant <=> other.instant
    end

    def ==(other)
      (self <=> other)&.zero? || false
    end

    def same?(other)
      other.is_a?(DateAndTime) && @date == other.date && @time.same?(other.time)
    end

    def eql?(other)
      same?(other)
    end

    def hash
      [@date, @time].hash
    end

    def weekday
      @date.cwday
    end

    def time_offset
      @time.time_offset
    end

    def to_s
      "#{Temporal.date_text(@date)}T#{@time}"
    end
    alias inspect to_s

    def as_json(*)
      to_s
    end

    # A Ruby Time: in its zone when it has a zone ID, otherwise at its
    # offset, UTC when local.
    def to_time
      time = ::Time.new(year, month, day, hour, minute, ruby_second, utc_offset || 0)
      tz = zone && Temporal.zone(zone)
      tz ? time.getlocal(tz) : time
    end

    # A Ruby DateTime, at its offset (its zone's, for a zone ID), UTC when
    # local.
    def to_datetime
      ::DateTime.new(year, month, day, hour, minute, ruby_second, Rational(utc_offset || 0, 86_400))
    end

    def to_date
      @date
    end

    # A TimeWithZone for a zone ID, otherwise a DateTime (UTC when local).
    # Needs ActiveSupport.
    def to_active_support
      raise NotImplementedError, "to_active_support needs ActiveSupport" unless defined?(ActiveSupport::TimeZone)

      if zone
        ActiveSupport::TimeZone[zone].local(year, month, day, hour, minute, ruby_second)
      else
        ::DateTime.new(year, month, day, hour, minute, ruby_second, Rational(offset || 0, 86_400))
      end
    rescue StandardError
      self
    end

    private

    def ruby_second
      Rational(@time.second.to_s)
    end
  end

  # A duration: years and months (a whole number of months), or days and
  # time (a number of seconds).
  class Duration
    include Comparable

    attr_reader :kind, :value

    YEARS_MONTHS = /\A(-)?P(?:(\d+)Y)?(?:(\d+)M)?\z/
    DAYS_TIME = /\A(-)?P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d*)?)S)?)?\z/

    def self.years_months(months)
      new(:years_months, months)
    end

    def self.days_time(seconds)
      new(:days_time, Number.result(seconds))
    end

    def self.parse(text)
      if (match = YEARS_MONTHS.match(text)) && (match[2] || match[3])
        sign = match[1] ? -1 : 1
        years_months(sign * (match[2].to_i * 12 + match[3].to_i))
      elsif (match = DAYS_TIME.match(text)) && match[2..].any? && !text.end_with?("T")
        sign = match[1] ? -1 : 1
        seconds = Number.add(match[2].to_i * 86_400 + match[3].to_i * 3600 + match[4].to_i * 60, BigDecimal(match[5] || "0"))
        days_time(Number.multiply(sign, seconds))
      end
    end

    # An ActiveSupport::Duration of only years and months, or only weeks,
    # days, hours, minutes and seconds. One that mixes the two, like
    # 1.month + 1.day, is a days and time duration of its seconds.
    def self.from_ruby(duration)
      parts = duration.parts
      months = parts.fetch(:years, 0) * 12 + parts.fetch(:months, 0)
      seconds = Number.add(parts.fetch(:weeks, 0) * 604_800 + parts.fetch(:days, 0) * 86_400 +
                           parts.fetch(:hours, 0) * 3600 + parts.fetch(:minutes, 0) * 60,
                           Number.decimal(parts.fetch(:seconds, 0)))
      if seconds.zero? then years_months(months.to_i)
      elsif months.zero? then days_time(seconds)
      else days_time(Number.decimal(duration.value))
      end
    end

    def initialize(kind, value)
      @kind = kind
      @value = value
      freeze
    end

    def years_months?
      @kind == :years_months
    end

    def days_time?
      @kind == :days_time
    end

    def negative?
      @value.negative?
    end

    def zero?
      @value.zero?
    end

    def -@
      Duration.new(@kind, Number.negate(@value))
    end

    def abs
      negative? ? -self : self
    end

    def with_value(value)
      years_months? ? Duration.years_months(value) : Duration.days_time(value)
    end

    def <=>(other)
      return nil unless other.is_a?(Duration) && other.kind == @kind

      @value <=> other.value
    end

    def ==(other)
      (self <=> other)&.zero? || false
    end
    alias eql? ==

    def hash
      [@kind, @value].hash
    end

    def same?(other)
      self == other
    end

    # The parts, signed: years and months, or days, hours, minutes and
    # seconds.
    def parts
      sign = negative? ? -1 : 1
      if years_months?
        years, months = @value.abs.divmod(12)
        { years: sign * years, months: sign * months }
      else
        days, rest = @value.abs.divmod(86_400)
        hours, rest = rest.divmod(3600)
        minutes, seconds = rest.divmod(60)
        { days: sign * days.to_i, hours: sign * hours.to_i, minutes: sign * minutes.to_i,
          seconds: Number.result(Number.multiply(sign, seconds)) }
      end
    end

    def to_s
      parts = self.parts.transform_values(&:abs)
      sign = negative? ? "-" : ""
      if years_months?
        text = "#{"#{parts[:years]}Y" unless parts[:years].zero?}#{"#{parts[:months]}M" unless parts[:months].zero?}"
        "#{sign}P#{text.empty? ? '0M' : text}"
      else
        time = "#{"#{parts[:hours]}H" unless parts[:hours].zero?}#{"#{parts[:minutes]}M" unless parts[:minutes].zero?}" \
               "#{"#{Number.to_text(parts[:seconds])}S" unless parts[:seconds].zero?}"
        days = parts[:days].zero? ? "" : "#{parts[:days]}D"
        return "PT0S" if days.empty? && time.empty?

        "#{sign}P#{days}#{"T#{time}" unless time.empty?}"
      end
    end
    alias inspect to_s

    def as_json(*)
      to_s
    end

    # The length in seconds, an Integer when whole, otherwise a Float. A years
    # and months duration has no fixed length, so it raises ArgumentError.
    def to_seconds
      raise ArgumentError, "#{self} is years and months, which have no fixed number of seconds" if years_months?

      Value.to_ruby(@value)
    end

    # The number of months. A days and time duration raises ArgumentError.
    def to_months
      raise ArgumentError, "#{self} is days and time, not months" unless years_months?

      @value
    end

    # An ActiveSupport::Duration of the same parts. Needs ActiveSupport.
    def to_active_support
      raise NotImplementedError, "to_active_support needs ActiveSupport" unless defined?(ActiveSupport::Duration)

      parts = self.parts
      if years_months?
        ActiveSupport::Duration.years(parts[:years]) + ActiveSupport::Duration.months(parts[:months])
      else
        ActiveSupport::Duration.days(parts[:days]) + ActiveSupport::Duration.hours(parts[:hours]) +
          ActiveSupport::Duration.minutes(parts[:minutes]) + ActiveSupport::Duration.seconds(Value.to_ruby(parts[:seconds]))
      end
    end
  end
end
