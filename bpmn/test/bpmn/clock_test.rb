# frozen_string_literal: true

require "test_helper"
require "active_support/core_ext/object/json" # to compare with

module BPMN
  describe Clock do
    let(:berlin) { Clock.zone("Europe/Berlin") }

    describe :as_json do
      it "should write what ActiveSupport writes, as saved states were" do
        value = {
          time:     Time.utc(2030, 1, 1, 9, 0, 0.5r),
          offset:   Time.new(2030, 1, 1, 9, 0, 0, "+01:00"),
          zoned:    Time.utc(2030, 7, 1, 9).in_time_zone("Europe/Berlin"),
          datetime: DateTime.new(2030, 1, 1, 9, 0, 0, "+02:00"),
          date:     Date.new(2030, 1, 1),
          decimal:  BigDecimal("1.50"),
          float:    1.5,
          nan:      Float::NAN,
          symbol:   :a,
          list:     [1, "a", nil, true, { b: 2 }],
          1 => "integer key",
        }
        _(Clock.as_json(value)).must_equal value.as_json
        _(Clock.as_json(Time.utc(2030, 1, 1).getlocal(berlin))).must_equal "2030-01-01T01:00:00.000+01:00"
      end

      it "should write a number ActiveSupport writes as itself as its text" do
        _(Clock.as_json([Rational(1, 3), Complex(1, 2)])).must_equal JSON.parse(ActiveSupport::JSON.encode([Rational(1, 3), Complex(1, 2)]))
      end

      it "should write FEEL's values as they write themselves" do
        _(Clock.as_json([FEEL::Duration.parse("PT1H"), FEEL.evaluate('@"2030-01-01T09:00:00@Europe/Berlin"')]))
          .must_equal ["PT1H", "2030-01-01T09:00:00@Europe/Berlin"]
      end
    end

    describe :add do
      it "should add days on the wall clock, across a change to summer time" do
        time = Clock.local(berlin, 2024, 3, 30, 9)
        _(Clock.add(time, "P1D")).must_equal Clock.local(berlin, 2024, 3, 31, 9)
        _(Clock.add(time, "P1D").utc_offset).must_equal 7200
        _(Clock.add(time, "PT24H")).must_equal Clock.local(berlin, 2024, 3, 31, 10)
      end

      it "should add months to the end of a shorter month" do
        _(Clock.add(Time.utc(2024, 1, 31, 9), "P1M")).must_equal Time.utc(2024, 2, 29, 9)
        _(Clock.add(Time.utc(2024, 1, 31, 9), FEEL::Duration.parse("-P1Y"))).must_equal Time.utc(2023, 1, 31, 9)
      end

      it "should add what ActiveSupport adds" do
        time = Time.utc(2024, 3, 30, 9).in_time_zone("Europe/Berlin")
        ["P1Y2M4DT5H6M7.5S", "P2W", "-P1DT1H", "PT90M"].each do |text|
          _(Clock.add(time, text)).must_equal time + ActiveSupport::Duration.parse(text)
        end
        _(Clock.add(time, 3.days + 2.hours)).must_equal time + 3.days + 2.hours
        _(Clock.add(time, 30)).must_equal time + 30
      end

      it "should add fractions and signs ActiveSupport takes" do
        time = Time.utc(2024, 3, 30, 9).in_time_zone("Europe/Berlin")
        ["PT1.5H", "PT0.5M", "P0.5D", "P1DT0,5S", "P1.5W", "P-1D", "PT-1H", "-PT1.5H"].each do |text|
          _(Clock.add(time, text)).must_equal time + ActiveSupport::Duration.parse(text), text
        end
        _(Clock.add(time, 1.5.days)).must_equal time + 1.5.days
      end

      it "should refuse a fraction of a month, which has no length" do
        _(Clock.add(Time.utc(2030, 1, 31), "P1.5Y")).must_equal Time.utc(2031, 7, 31)
        _(Clock.add(Time.utc(2030, 1, 31), "P1.5Y").utc?).must_equal true
        _ { Clock.add(Time.now, "P0.5M") }.must_raise ArgumentError
      end

      it "should add to a DateTime at its offset" do
        added = Clock.add(DateTime.new(2030, 1, 31, 9, 0, 0, "+02:00"), "P1M")
        _(added).must_equal Time.new(2030, 2, 28, 9, 0, 0, "+02:00")
        _(added.utc_offset).must_equal 7200
      end

      it "should add days on the machine's wall clock to a local Time" do
        zone = ENV.fetch("TZ", nil)
        ENV["TZ"] = "America/New_York"
        time = Time.local(2026, 3, 7, 12)
        _(Clock.add(time, "P1D")).must_equal Time.local(2026, 3, 8, 12)
        _(Clock.add(time, "P1D").utc_offset).must_equal(-4 * 3600)
        _(Clock.add(time, "P1M")).must_equal Time.local(2026, 4, 7, 12)
      ensure
        ENV["TZ"] = zone
      end

      it "should refuse what isn't a duration" do
        _ { Clock.add(Time.now, "P") }.must_raise ArgumentError
        _ { Clock.add(Time.now, "PT") }.must_raise ArgumentError
        _ { Clock.add(Time.now, "1 day") }.must_raise ArgumentError
      end
    end

    describe :local do
      it "should move a time summer time skips on an hour, as ActiveSupport does" do
        _(Clock.local(berlin, 2024, 3, 31, 2, 30)).must_equal Time.utc(2024, 3, 31, 1, 30)
        _(Clock.local(berlin, 2024, 3, 31, 2, 30)).must_equal ActiveSupport::TimeZone["Europe/Berlin"].local(2024, 3, 31, 2, 30)
      end

      it "should take the first of an hour repeated" do
        _(Clock.local(berlin, 2024, 10, 27, 2, 30)).must_equal Time.utc(2024, 10, 27, 0, 30)
      end
    end

    describe :parse_time do
      it "should fill in today's date in the zone, as ActiveSupport does" do
        travel_to Time.utc(2030, 1, 1, 23, 30) do
          _(Clock.parse_time("09:00", time_zone: "Asia/Tokyo")).must_equal ActiveSupport::TimeZone["Asia/Tokyo"].parse("09:00")
          _(Clock.parse_time("09:00", time_zone: "Asia/Tokyo")).must_equal Time.utc(2030, 1, 2, 0)
        end
      end

      it "should read an offset, a zone id, or the wall clock of the zone given" do
        _(Clock.parse_time("2030-01-01T09:00:00+02:00", time_zone: "UTC")).must_equal Time.utc(2030, 1, 1, 7)
        zoned = Clock.parse_time("2030-01-01T09:00:00[Europe/Berlin]", time_zone: "UTC")
        _(zoned).must_equal Time.utc(2030, 1, 1, 8)
        _(zoned.zone).must_equal berlin
        _(Clock.parse_time("2030-01-01T09:00:00", time_zone: "Europe/Berlin")).must_equal Time.utc(2030, 1, 1, 8)
        _(Clock.parse_time("2030-01-01", time_zone: "UTC")).must_equal Time.utc(2030, 1, 1)
        _ { Clock.parse_time("soon", time_zone: "UTC") }.must_raise ArgumentError
        _ { Clock.parse_time("2030-01-01", time_zone: "Nowhere/Else") }.must_raise ArgumentError
      end
    end

    describe :zone do
      it "should take a zone id, a Rails zone name, or an ActiveSupport::TimeZone" do
        _(Clock.zone("Europe/Berlin")).must_equal berlin
        _(Clock.zone("Berlin")).must_equal berlin
        _(Clock.zone(ActiveSupport::TimeZone["Berlin"])).must_equal berlin
        _(Clock.zone("Nowhere/Else")).must_be_nil
      end
    end
  end
end
