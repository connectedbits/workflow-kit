# frozen_string_literal: true

require "test_helper"

module BPMN
  describe Cron do
    let(:tuesday) { Time.utc(2030, 1, 1, 8, 59, 59) }

    def next_after(expression, time = tuesday)
      Cron.new(expression).next_after(time)
    end

    it "should match each field" do
      _(next_after("0 0 9 * * MON-FRI")).must_equal Time.utc(2030, 1, 1, 9)
      _(next_after("*/15 * * * * *")).must_equal Time.utc(2030, 1, 1, 9)
      _(next_after("30 5-55/10 * * * *")).must_equal Time.utc(2030, 1, 1, 9, 5, 30)
      _(next_after("0 0 0 1 JAN,JUL ?")).must_equal Time.utc(2030, 7, 1)
    end

    it "should run on the wall clock of a time zone" do
      _(Cron.new("0 0 9 * * *", time_zone: "Europe/Berlin").next_after(tuesday)).must_equal Time.utc(2030, 1, 2, 8)
      _(Cron.new("CRON_TZ=Europe/Berlin 0 0 9 * * *", time_zone: "Asia/Tokyo").next_after(tuesday)).must_equal Time.utc(2030, 1, 2, 8)
      _(Cron.new("TZ=Europe/Berlin @daily").next_after(tuesday)).must_equal Time.utc(2030, 1, 1, 23)
      _(Cron.cron?("CRON_TZ=Europe/Berlin 0 0 9 * * *")).must_equal true
      _ { Cron.new("CRON_TZ=Mars/Olympus 0 0 9 * * *") }.must_raise Cron::Invalid
    end

    # New York, 2030: clocks go forward at 2:00 on March 10, back at 2:00 on November 3.
    it "should skip a time summer time skips, and fire once in an hour repeated" do
      new_york = ->(expression, time) { Cron.new(expression, time_zone: "America/New_York").next_after(time) }
      _(new_york.("0 30 2 * * *", Time.utc(2030, 3, 10, 5))).must_equal Time.utc(2030, 3, 11, 6, 30)
      first = new_york.("0 30 1 * * *", Time.utc(2030, 11, 3, 4))
      _(first).must_equal Time.utc(2030, 11, 3, 5, 30)
      _(new_york.("0 30 1 * * *", first)).must_equal Time.utc(2030, 11, 4, 6, 30)
    end

    it "should move nW and LW to a weekday in the same month" do
      _(next_after("0 0 0 1W * ?", Time.utc(2030, 5, 15))).must_equal Time.utc(2030, 6, 3) # June 1 is a Saturday
      _(next_after("0 0 0 LW * ?", Time.utc(2030, 3, 1))).must_equal Time.utc(2030, 3, 29) # March 31 is a Sunday
      _(next_after("0 0 0 31W * ?", Time.utc(2030, 4, 1))).must_equal Time.utc(2030, 5, 31) # April has no 31st
    end

    it "should start a step at a number" do
      _(next_after("0 50/5 * * * *")).must_equal Time.utc(2030, 1, 1, 9, 50)
    end

    it "should refuse what it can't read" do
      ["0 0 0 32W * ?", "0 */0 * * * *", "0 5-1 * * * *", "0 0 0 * FOO ?", "0 0 0 * *"].each do |expression|
        _ { Cron.new(expression) }.must_raise Cron::Invalid
      end
    end

    it "should take only a later time" do
      _(next_after("0 0 9 * * *", Time.utc(2030, 1, 1, 9))).must_equal Time.utc(2030, 1, 2, 9)
    end

    it "should read Spring's day forms" do
      _(next_after("0 0 0 L * ?")).must_equal Time.utc(2030, 1, 31)
      _(next_after("0 0 0 L-2 * ?")).must_equal Time.utc(2030, 1, 29)
      _(next_after("0 0 0 ? * FRI#2")).must_equal Time.utc(2030, 1, 11)
      _(next_after("0 0 0 ? * 5L")).must_equal Time.utc(2030, 1, 25)
      _(next_after("0 0 12 15W * ?", Time.utc(2030, 6, 1))).must_equal Time.utc(2030, 6, 14, 12) # the 15th is a Saturday
      _(next_after("0 0 0 LW * ?", Time.utc(2030, 8, 1))).must_equal Time.utc(2030, 8, 30) # the 31st is a Saturday
      _(next_after("0 0 0 * * 7")).must_equal Time.utc(2030, 1, 6) # 0 and 7 are Sunday
    end

    it "should need both day fields to match, as Spring does" do
      _(next_after("0 0 0 1 * MON")).must_equal Time.utc(2030, 4, 1)
    end

    it "should read the macros" do
      _(next_after("@weekly")).must_equal Time.utc(2030, 1, 6)
      _(next_after("@daily")).must_equal Time.utc(2030, 1, 2)
    end

    it "should give nil for a day that never comes" do
      _(next_after("0 0 0 30 2 ?")).must_be_nil
    end

    it "should refuse what it can't read" do
      ["0 0 * * *", "0 0 25 * * *", "0 0 0 * * MON#x", "0 0 0 5-1 * *", "0 */0 * * * *"].each do |expression|
        _ { Cron.new(expression) }.must_raise Cron::Invalid
      end
    end
  end
end
