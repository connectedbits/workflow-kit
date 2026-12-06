# frozen_string_literal: true

require "test_helper"

module FEEL
  # Dates, times and durations (DMN 1.5 sections 10.3.2.3.4 to 10.3.2.3.8).
  describe "temporal values" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    describe "constructors" do
      it "should build dates from strings, parts and dates and times" do
        _(evaluate("date(2019, 9, 17)")).must_equal Date.new(2019, 9, 17)
        _(evaluate('date(date and time("2019-09-17T10:00:00Z"))')).must_equal Date.new(2019, 9, 17)
        _(evaluate('date("-0001-12-31")')).must_equal Date.new(-1, 12, 31)
        _(evaluate('date("99999-12-31")')).must_equal Date.new(99_999, 12, 31)
      end

      it "should be null for dates that don't exist or aren't in the literal form" do
        _(evaluate("date(2019, 2, 29)")).must_be_nil
        _(evaluate("date(2017, -8, 2)")).must_be_nil
        _(evaluate("date(-1000999999, 12, 1)")).must_be_nil
        _(evaluate('date("2019-9-17")')).must_be_nil
        _(evaluate('date("012019-09-17")')).must_be_nil
      end

      it "should build times with an offset, a zone, or neither" do
        _(evaluate('time("10:30:00")').to_s).must_equal "10:30:00"
        _(evaluate('time("10:30:00.25Z")').to_s).must_equal "10:30:00.25Z"
        _(evaluate('time("10:30:00@Europe/Paris")').to_s).must_equal "10:30:00@Europe/Paris"
        _(evaluate('string(time(11, 59, 45, duration("PT2H45M55S")))')).must_equal "11:59:45+02:45:55"
        _(evaluate('time(date and time("2012-12-25T11:00:00Z"))').to_s).must_equal "11:00:00Z"
        _(evaluate('time(date("2017-08-10"))').to_s).must_equal "00:00:00Z"
        _(evaluate('time("24:00:00")').to_s).must_equal "00:00:00"
      end

      it "should be null for times out of range" do
        _(evaluate('time("25:00:00")')).must_be_nil
        _(evaluate('time("10:30:00+15:00")')).must_be_nil
        _(evaluate('time("10:30:00@Mars/Olympus")')).must_be_nil
        _(evaluate("time(10, 60, 0)")).must_be_nil
      end

      it "should build dates and times" do
        _(evaluate('string(date and time(date("2017-01-01"), time("23:59:01")))')).must_equal "2017-01-01T23:59:01"
        _(evaluate('string(date and time("2021-01-01T24:00:00"))')).must_equal "2021-01-02T00:00:00"
        _(evaluate('date and time("2017-12-31T13:20:00+02:00@Europe/Paris")')).must_be_nil
        _(evaluate('date and time(date("2017-08-10"), null)')).must_be_nil
      end

      it "should build the two kinds of duration" do
        _(evaluate('string(duration("P0Y13M"))')).must_equal "P1Y1M"
        _(evaluate('string(duration("P0DT25H"))')).must_equal "P1DT1H"
        _(evaluate('string(duration("-PT1.5S"))')).must_equal "-PT1.5S"
        _(evaluate('string(duration("PT0.S"))')).must_equal "PT0S"
        _(evaluate('duration("P1Y2D")')).must_be_nil
        _(evaluate('duration("PT")')).must_be_nil
        _(evaluate('string(years and months duration(date("2011-12-22"), date("2013-08-24")))')).must_equal "P1Y8M"
        _(evaluate('string(years and months duration(date("2013-08-24"), date("2011-12-22")))')).must_equal "-P1Y8M"
      end
    end

    describe "arithmetic" do
      it "should keep the kinds of duration apart" do
        _(evaluate('string(@"P1Y" + @"P2M")')).must_equal "P1Y2M"
        _(evaluate('@"P1Y" + @"P1D"')).must_be_nil
        _(evaluate('@"P1Y" / @"P1M"')).must_equal 12
        _(evaluate('@"P1Y" / @"P1D"')).must_be_nil
        _(evaluate('string(@"P1Y11M" * -2.5)')).must_equal "-P4Y9M"
        _(evaluate('@"P1D" / 0')).must_be_nil
      end

      it "should move times around midnight" do
        _(evaluate('string(time("23:59:00Z") + duration("PT2M"))')).must_equal "00:01:00Z"
        _(evaluate('time("10:00:00") + duration("P1M")')).must_be_nil
      end

      it "should follow a zone's offset across a daylight saving change" do
        _(evaluate('string(@"2019-03-31T01:30:00@Europe/Paris" + @"PT1H")')).must_equal "2019-03-31T03:30:00@Europe/Paris"
      end

      it "should subtract only when both or neither have an offset" do
        _(evaluate('string(@"2021-01-02T10:10:10+01:00" - @"2021-01-01T10:10:10@Europe/Paris")')).must_equal "P1D"
        _(evaluate('@"2021-01-02T10:10:10+01:00" - @"2021-01-01T10:10:10"')).must_be_nil
        _(evaluate('string(@"2021-01-02T00:00:00Z" - @"2021-01-02")')).must_equal "PT0S"
      end
    end

    describe "comparison" do
      it "should compare instants, a local one taking the other's offset" do
        _(evaluate('time("10:00:00+01:00") = time("09:00:00Z")')).must_equal true
        _(evaluate('@"2021-01-01T10:00:00" < @"2021-01-01T10:30:00+05:00"')).must_equal true
        _(evaluate('@"2021-01-01T10:00:00@Europe/Paris" = @"2021-01-01T09:00:00Z"')).must_equal true
      end

      it "should be null for values that can't be compared" do
        _(evaluate('@"P1Y" < @"P1D"')).must_be_nil
        _(evaluate('date("2021-01-01") < time("10:00:00")')).must_be_nil
        _(evaluate('1 < "a"')).must_be_nil
      end

      it "should tell the same value apart from an equal one with is" do
        _(evaluate('is(time("10:00:00+01:00"), time("09:00:00Z"))')).must_equal false
        _(evaluate('is(time("10:00:00+01:00"), time("10:00:00+01:00"))')).must_equal true
        _(evaluate('is(@"P0D", @"P0M")')).must_equal false
        _(evaluate('is(date("2012-12-25"), date and time("2012-12-25T00:00:00"))')).must_equal false
        _(evaluate("is(1, 1.0)")).must_equal true
        _(evaluate('is(value1: @"2021-02-13")')).must_equal false
      end
    end

    describe "properties" do
      it "should have the parts of each type" do
        _(evaluate('@"2018-12-10T10:30:01.5+05:00".second')).must_equal 1.5
        _(evaluate('@"2018-12-10T10:30:00+05:00".time offset')).must_equal Duration.parse("PT5H")
        _(evaluate('@"2018-12-10T10:30:00@Etc/UTC".timezone')).must_equal "Etc/UTC"
        _(evaluate('@"2018-12-10".weekday')).must_equal 1
        _(evaluate('@"-P1Y8M".months')).must_equal(-8)
      end

      it "should be null for parts it doesn't have" do
        _(evaluate('time("10:30:00").time offset')).must_be_nil
        _(evaluate('time("10:30:00").timezone')).must_be_nil
        _(evaluate('@"2018-12-10T10:30:00@Etc/UTC".time offset')).must_be_nil
        _(evaluate('duration("P1Y").days')).must_be_nil
        _(evaluate('date("2018-12-10").hour')).must_be_nil
      end
    end

    describe "Ruby values" do
      it "should take Ruby dates, times and durations" do
        _(evaluate("t + d", t: Time.utc(2020, 1, 1, 10), d: 2.hours)).must_equal DateTime.new(2020, 1, 1, 12)
        _(evaluate("t.hour", t: Time.find_zone("Europe/Paris").local(2020, 1, 1, 10))).must_equal 10
        _(evaluate("t.timezone", t: Time.find_zone("Europe/Paris").local(2020, 1, 1, 10))).must_equal "Europe/Paris"
        _(evaluate("d.months", d: 14.months)).must_equal 2
        _(evaluate("t + d", t: TimeOfDay.new(23, 0, 0), d: 2.hours).to_s).must_equal "01:00:00"
      end

      it "should take a duration that mixes kinds as days and time" do
        _(evaluate("d.days", d: 1.month + 1.day)).must_equal 31
      end

      # ActiveSupport before 8 converts a DateTime to the host's local time.
      it "should keep a Ruby DateTime's offset" do
        t = DateTime.new(2020, 1, 1, 10, 0, 0, "+05:00")
        _(evaluate("t.hour", t: t)).must_equal 10
        _(evaluate("t.time offset", t: t)).must_equal Duration.parse("PT5H")
        _(evaluate("t", t: t)).must_equal t
      end

      it "should convert values inside lists and contexts" do
        _(evaluate("x.times[1] < x.times[2]", x: { times: [Time.utc(2020), Time.utc(2021)] })).must_equal true
      end

      it "should give FEEL's own date and times and durations back" do
        _(evaluate('@"2020-01-01T10:00:00+02:00"')).must_equal DateAndTime.parse("2020-01-01T10:00:00+02:00")
        _(evaluate('@"P1Y2M"')).must_equal Duration.parse("P1Y2M")
        _(evaluate('[@"P1D"]')).must_equal [Duration.parse("P1D")]
        _(evaluate('@"2020-01-01"')).must_equal Date.new(2020, 1, 1)
      end

      it "should convert FEEL's date and times for Ruby" do
        offset = evaluate('@"2020-01-01T10:00:00.5+02:00"')
        _(offset.to_time).must_equal Time.new(2020, 1, 1, 10, 0, Rational(1, 2), "+02:00")
        _(offset.to_time.utc_offset).must_equal 7200
        _(offset.to_datetime).must_equal DateTime.new(2020, 1, 1, 10, 0, Rational(1, 2), "+02:00")
        _(offset.to_date).must_equal Date.new(2020, 1, 1)

        zoned = evaluate('@"2020-07-01T10:00:00@Europe/Paris"').to_time
        _(zoned.utc_offset).must_equal 7200
        _(zoned.zone.identifier).must_equal "Europe/Paris"
        _(evaluate('@"2020-01-01T10:00:00@Europe/Paris"').to_datetime.offset).must_equal Rational(1, 24)

        _(evaluate('@"2020-01-01T10:00:00"').to_time).must_equal Time.utc(2020, 1, 1, 10)
      end

      it "should convert a date and time a change of summer time skips or repeats, as ActiveSupport has it" do
        berlin = ActiveSupport::TimeZone["Europe/Berlin"]
        { "2024-03-31T02:30:00" => "skipped", "2024-10-27T02:30:00" => "repeated" }.each do |text, what|
          value = evaluate("date and time(\"#{text}@Europe/Berlin\")")
          _(value.to_time).must_equal berlin.parse(text), what
          _(value.to_datetime).must_equal berlin.parse(text), what
          _(value.to_time.zone.identifier).must_equal "Europe/Berlin"
        end
      end

      it "should convert FEEL's durations for Ruby" do
        _(evaluate('@"PT1.5S"').to_seconds).must_equal 1.5
        _(evaluate('@"P1DT1H"').to_seconds).must_equal 90_000
        _(evaluate('@"-P1Y2M"').to_months).must_equal(-14)
        _ { evaluate('@"P1M"').to_seconds }.must_raise ArgumentError
        _ { evaluate('@"P1D"').to_months }.must_raise ArgumentError
      end

      it "should give ActiveSupport values back for ActiveSupport" do
        with_ruby_values(:active_support) do
          _(evaluate('@"2020-01-01T10:00:00+02:00"')).must_equal DateTime.new(2020, 1, 1, 10, 0, 0, "+02:00")
          _(evaluate('@"2020-01-01T10:00:00@Europe/Paris"')).must_be_kind_of ActiveSupport::TimeWithZone
          _(evaluate('@"P1Y2M"')).must_equal 1.year + 2.months
          _(evaluate('@"PT1.5S"')).must_equal 1.5.seconds
          _(evaluate('[@"P1D"]')).must_equal [1.day]
        end
        _(evaluate('@"P1Y2M"').to_active_support).must_equal 1.year + 2.months
      end

      it "should only take :feel or :active_support for ruby_values" do
        _ { FEEL.config.ruby_values = :ruby }.must_raise ArgumentError
      end

      it "should give Ruby functions FEEL's values, or ActiveSupport's for ActiveSupport" do
        FEEL.config.functions = { "hours in" => ->(d) { d.to_seconds / 3600 } }
        _(evaluate('hours in(@"P1D")')).must_equal 24
        FEEL.config.functions = { "hours in" => ->(d) { d.in_hours } }
        with_ruby_values(:active_support) { _(evaluate('hours in(@"P1D")')).must_equal 24 }
      ensure
        FEEL.config.functions = {}
      end

      it "should test Ruby values" do
        _(FEEL.test(Time.utc(2020, 1, 1, 10), '< @"2020-01-01T11:00:00Z"')).must_equal true
        _(FEEL.test(3.days, '@"P3D"')).must_equal true
      end
    end

    describe "duration arithmetic" do
      it "should subtract durations of the same kind, and make mixed kinds null" do
        _(evaluate('duration("P2D") - duration("PT12H") = duration("PT36H")')).must_equal true
        _(evaluate('duration("P1Y") - duration("P2M") = duration("P10M")')).must_equal true
        _(evaluate('duration("P1Y") - duration("P1D")')).must_be_nil
      end
    end
  end
end
