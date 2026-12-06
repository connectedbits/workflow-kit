# frozen_string_literal: true

module BPMN
  # A cron expression as Zeebe takes one in a timer cycle, in Spring's form
  # of six fields: second, minute, hour, day of month, month, day of week
  # (`0 0 9 * * MON-FRI`). Each field takes `*`, `?` (in the day fields),
  # numbers, names (JAN, MON), ranges, lists and steps (`*/15`, `5-55/10`);
  # the day of month also `L`, `L-3`, `15W` and `LW`, and the day of week
  # `5L` (the last Friday) and `MON#2`. When both day fields are given, a
  # day must match both, as in Spring.
  #
  # It runs on the wall clock of a time zone: the context's (UTC unless set,
  # see Configuration#time_zone), or one the expression names first, as in
  # `CRON_TZ=Europe/Berlin 0 0 9 * * MON-FRI` (also `TZ=`), an extension
  # Zeebe doesn't read. A time that a change to summer time skips is
  # skipped; an hour the change back repeats fires the first time only.
  class Cron
    MACROS = {
      "@yearly"   => "0 0 0 1 1 *",
      "@annually" => "0 0 0 1 1 *",
      "@monthly"  => "0 0 0 1 * *",
      "@weekly"   => "0 0 0 * * 0",
      "@daily"    => "0 0 0 * * *",
      "@midnight" => "0 0 0 * * *",
      "@hourly"   => "0 0 * * * *",
    }.freeze
    MONTHS = %w[JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC].each_with_index.to_h { |name, index| [name, index + 1] }.freeze
    DAYS = %w[SUN MON TUE WED THU FRI SAT].each_with_index.to_h.freeze

    class Invalid < ArgumentError; end

    ZONE_PREFIX = /\A(?:CRON_)?TZ=(\S+)\s+/

    def self.cron?(text)
      text = text.to_s.strip.sub(ZONE_PREFIX, "")
      MACROS.key?(text.downcase) || text.split(/\s+/).size == 6
    end

    attr_reader :time_zone

    def initialize(text, time_zone: "UTC")
      @text = text.to_s.strip
      expression = @text.sub(ZONE_PREFIX) { time_zone = ::Regexp.last_match(1); "" }
      @time_zone = BPMN.time_zone(time_zone) or raise Invalid, "#{@text.inspect}: no time zone #{time_zone.inspect}"
      fields = (MACROS[expression.downcase] || expression).split(/\s+/)
      raise Invalid, "#{@text.inspect} is not a cron expression of six fields" unless fields.size == 6

      @seconds = values(fields[0], 0..59)
      @minutes = values(fields[1], 0..59)
      @hours = values(fields[2], 0..23)
      @day_of_month = fields[3].upcase
      @months = values(fields[4], 1..12, MONTHS)
      @day_of_week = fields[5].upcase
      # Checked here, so an invalid one raises now, not when it's matched.
      day_of_month?(Date.new(2000, 1, 1))
      day_of_week?(Date.new(2000, 1, 1))
    end

    # The first time after `time` that matches, to the second, in UTC; nil
    # if none does within five years (such as the 30th of February).
    def next_after(time)
      time = time.in_time_zone(time_zone).change(usec: 0)
      # A time at or before this on the wall clock is an hour repeated.
      after = wall_clock(time)
      time += 1
      limit = time + 5.years
      while time < limit
        unless @months.include?(time.month)
          time = (time.beginning_of_month + 1.month).beginning_of_month
          next
        end
        unless day?(time.to_date)
          time = time.beginning_of_day + 1.day
          next
        end
        unless @hours.include?(time.hour)
          time = time.beginning_of_hour + 1.hour
          next
        end
        unless @minutes.include?(time.min)
          time = time.beginning_of_minute + 1.minute
          next
        end
        unless @seconds.include?(time.sec) && wall_clock(time) > after
          time += 1
          next
        end
        return time.utc
      end
      nil
    end

    def to_s
      @text
    end

    private

    def wall_clock(time)
      time.strftime("%Y%m%d%H%M%S")
    end

    def day?(date)
      day_of_month?(date) && day_of_week?(date)
    end

    def day_of_month?(date)
      last = date.end_of_month.day
      case @day_of_month
      when "*", "?" then true
      when "L" then date.day == last
      when /\AL-(\d+)\z/ then date.day == last - ::Regexp.last_match(1).to_i
      when "LW" then date == weekday_near(date.change(day: last))
      when /\A(\d+)W\z/
        day = ::Regexp.last_match(1).to_i
        raise Invalid, "#{@text.inspect}: no day #{day}" unless day.between?(1, 31)

        day <= last && date == weekday_near(date.change(day: day))
      else values(@day_of_month, 1..31).include?(date.day)
      end
    end

    # The weekday nearest a date, in its month.
    def weekday_near(date)
      if date.saturday?
        date.day == 1 ? date + 2 : date - 1
      elsif date.sunday?
        date.day == date.end_of_month.day ? date - 2 : date + 1
      else
        date
      end
    end

    def day_of_week?(date)
      case @day_of_week
      when "*", "?" then true
      when /\A(\w+)L\z/ then date.wday == day_number(::Regexp.last_match(1)) && date + 7 > date.end_of_month
      when /\A(\w+)#(\d)\z/
        date.wday == day_number(::Regexp.last_match(1)) && (date.day - 1) / 7 + 1 == ::Regexp.last_match(2).to_i
      else values(@day_of_week, 0..7, DAYS).map { |day| day % 7 }.include?(date.wday)
      end
    end

    def day_number(text)
      values(text, 0..7, DAYS).first % 7
    end

    # The numbers a field allows, within the range.
    def values(field, range, names = {})
      field.upcase.split(",").flat_map do |part|
        base, step = part.split("/", 2)
        step = step && Integer(step, exception: false)
        raise Invalid, "#{@text.inspect}: bad step in #{part.inspect}" if part.include?("/") && !step&.positive?

        from, to = if base == "*" || base == "?"
                     [range.first, range.last]
                   elsif base.include?("-")
                     base.split("-", 2).map { |value| number(value, range, names) }
                   else
                     first = number(base, range, names)
                     [first, step ? range.last : first]
                   end
        raise Invalid, "#{@text.inspect}: #{part.inspect} runs backward" if from > to

        (from..to).step(step || 1).to_a
      end.uniq
    end

    def number(text, range, names)
      value = names[text] || Integer(text, exception: false)
      raise Invalid, "#{@text.inspect}: #{text.inspect} is not in #{range}" unless value && range.cover?(value)

      value
    end
  end
end
