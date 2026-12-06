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
