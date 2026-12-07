# frozen_string_literal: true

require "test_helper"

module FEEL
  describe LiteralExpression do
    describe :evaluate_feel do
      it "should give values as FEEL holds them" do
        expression = LiteralExpression.new(text: "a / 4")
        _(expression.evaluate_feel(a: 1)).must_equal(BigDecimal("0.25"))
        _(expression.evaluate(a: 1)).must_equal(0.25)
        _(LiteralExpression.new(text: "@\"10:30:00\"").evaluate_feel).must_be_kind_of(TimeOfDay)
      end
    end

    describe :valid? do
      it "should return true for valid expressions" do
        _(LiteralExpression.new(text: "(3 + 4) + 2").valid?).must_equal true
        _(LiteralExpression.new(text: '"HH:mm"').valid?).must_equal true
        _(LiteralExpression.new(text: "1 + 1").valid?).must_equal true
      end

      it "should return false for blank text" do
        _(LiteralExpression.new(text: "").valid?).must_equal false
        _(LiteralExpression.new(text: "   ").valid?).must_equal false
      end

      it "should return false for syntax errors" do
        _(LiteralExpression.new(text: 'HH:mm"').valid?).must_equal false
        _(LiteralExpression.new(text: '"""').valid?).must_equal false
        _(LiteralExpression.new(text: "1 +").valid?).must_equal false
      end
    end

    describe :data_types do
      describe :null do
        it "should eval null literal" do
          _(LiteralExpression.new(text: "null").evaluate).must_be_nil
        end
      end

      describe :number do
        it "should eval integer literal" do
          _(LiteralExpression.new(text: "314").evaluate).must_equal 314
          _(LiteralExpression.new(text: "(314)").evaluate).must_equal 314
        end

        it "should eval negative integers" do
          _(LiteralExpression.new(text: "-314").evaluate).must_equal(-314)
          _(LiteralExpression.new(text: "-(314)").evaluate).must_equal(-314)
        end

        it "should eval float literal" do
          _(LiteralExpression.new(text: "3.14").evaluate).must_equal 3.14
          _(LiteralExpression.new(text: "(3.14)").evaluate).must_equal 3.14
        end

        it "should eval negative floats" do
          _(LiteralExpression.new(text: "-3.14").evaluate).must_equal(-3.14)
          _(LiteralExpression.new(text: "-(3.14)").evaluate).must_equal(-3.14)
        end
      end

      describe :string do
        it "should eval string literals with double quotes" do
          _(LiteralExpression.new(text: '"hello"').evaluate).must_equal "hello"
        end

        it "should eval string literals with single quotes" do
          _(LiteralExpression.new(text: "'hello'").evaluate).must_equal "hello"
        end

        it "should handle unicode strings" do
          _(LiteralExpression.new(text: '"横綱"').evaluate).must_equal("横綱")
        end

        it "should handle string concatenation" do
          _(LiteralExpression.new(text: '"hello" + "world"').evaluate).must_equal("helloworld")
        end

        it "should handle string concatenation with null" do
          _(LiteralExpression.new(text: '"hello" + null').evaluate).must_be_nil
        end
      end

      describe :boolean do
        it "should eval true literal" do
          _(LiteralExpression.new(text: "true").evaluate).must_equal true
        end

        it "should eval false literal" do
          _(LiteralExpression.new(text: "false").evaluate).must_equal false
        end

        it "should eval not true literal" do
          _(LiteralExpression.new(text: "not(false)").evaluate).must_equal true
        end

        it "should eval not false literal" do
          _(LiteralExpression.new(text: "not(true)").evaluate).must_equal false
        end

        it "should eval not other literal" do
          _(LiteralExpression.new(text: "not(null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "not(1)"   ).evaluate).must_be_nil
        end
      end

      describe :temporal do
        it "should eval dates" do
          _(LiteralExpression.new(text: 'date("1963-12-23")').evaluate).must_equal Date.new(1963, 12, 23)
        end

        it "should access a property of a value that is already temporal" do
          _(LiteralExpression.new(text: "date(x).year").evaluate(x: Date.new(2020, 1, 1))).must_equal 2020
          _(LiteralExpression.new(text: 'date("2020-01-01").year').evaluate).must_equal 2020
        end

        it "should eval times" do
          # Ruby has no time of day, so a time is a FEEL::TimeOfDay.
          value = LiteralExpression.new(text: 'time("04:25:12")').evaluate
          _(value).must_equal TimeOfDay.new(4, 25, 12)
          _(value.to_s).must_equal "04:25:12"

          value = LiteralExpression.new(text: 'time("14:10:00+02:00")').evaluate
          _(value.offset).must_equal 7200
          _(value.to_s).must_equal "14:10:00+02:00"

          value = LiteralExpression.new(text: 'time("09:30:00@Europe/Rome")').evaluate
          _(value.zone).must_equal "Europe/Rome"
          _(value.to_s).must_equal "09:30:00@Europe/Rome"
        end

        it "should eval date and times" do
          value = LiteralExpression.new(text: 'date and time("2017-06-23T04:25:12")').evaluate
          _(value).must_be_kind_of DateAndTime
          _(value.to_s).must_equal "2017-06-23T04:25:12"
          _(value.to_datetime).must_equal DateTime.new(2017, 6, 23, 4, 25, 12)
        end

        it "should eval date and times as DateTimes for ActiveSupport" do
          with_ruby_values(:active_support) do
            value = LiteralExpression.new(text: 'date and time("2017-06-23T04:25:12")').evaluate
            _(value.class).must_equal DateTime
            _(value).must_equal DateTime.new(2017, 6, 23, 4, 25, 12)
          end
        end

        it "should eval durations" do
          value = LiteralExpression.new(text: 'duration("PT6H")').evaluate
          _(value).must_equal Duration.parse("PT6H")
          _(value.to_seconds).must_equal 21_600
        end

        it "should eval durations as ActiveSupport::Durations for ActiveSupport" do
          with_ruby_values(:active_support) do
            value = LiteralExpression.new(text: 'duration("PT6H")').evaluate
            _(value.class).must_equal ActiveSupport::Duration
            _(value / 1.hour).must_equal 6
          end
        end

        it "should support date math" do
          _(LiteralExpression.new(text: 'date("2019-01-01") + duration("P1D")').evaluate).must_equal Date.parse("2019-01-02")
        end

        it "should eval date properties" do
          _(LiteralExpression.new(text: 'date("1963-12-23").year').evaluate).must_equal 1963
          _(LiteralExpression.new(text: 'date("1963-12-23").month').evaluate).must_equal 12
          _(LiteralExpression.new(text: 'date("1963-12-23").day').evaluate).must_equal 23
          _(LiteralExpression.new(text: 'date("1963-12-23").weekday').evaluate).must_equal 1
        end

        it "should eval duration properties" do
          _(LiteralExpression.new(text: 'duration("P1Y6M").years').evaluate).must_equal 1
          _(LiteralExpression.new(text: 'duration("P1Y6M").months').evaluate).must_equal 6
          _(LiteralExpression.new(text: 'duration("P3DT6H30M").days').evaluate).must_equal 3
          _(LiteralExpression.new(text: 'duration("P3DT6H30M").hours').evaluate).must_equal 6
          _(LiteralExpression.new(text: 'duration("P3DT6H30M").minutes').evaluate).must_equal 30
        end

        it "should handle null values" do
          _(LiteralExpression.new(text: "date(null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "time(null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "date and time(null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "duration(null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "date(missing_var)").evaluate).must_be_nil
        end

        it "should eval @ literal dates" do
          _(LiteralExpression.new(text: '@"2020-04-06"').evaluate).must_equal Date.new(2020, 4, 6)
        end

        it "should eval @ literal times" do
          _(LiteralExpression.new(text: '@"08:00:00"').evaluate).must_be_kind_of TimeOfDay
        end

        it "should eval @ literal date-times" do
          _(LiteralExpression.new(text: '@"2020-04-06T08:00:00"').evaluate).must_be_kind_of DateAndTime
        end

        it "should eval @ literal durations" do
          _(LiteralExpression.new(text: '@"P5D"').evaluate).must_equal Duration.parse("P5D")
        end
      end

      describe :list do
        it "should eval list literals (arrays)" do
          _(LiteralExpression.new(text: "[ 2, 3, 4, 5 ]").evaluate).must_equal [2, 3, 4, 5]
          _(LiteralExpression.new(text: '["John", "Paul", "George", "Ringo"]').evaluate).must_equal ["John", "Paul", "George", "Ringo"]
          _(LiteralExpression.new(text: "[]").evaluate).must_equal []
        end
      end

      describe :context do
        it "should eval context literals (hashes)" do
          _(LiteralExpression.new(text: '{ "a": 1, "b": 2 }').evaluate).must_equal({ "a" => 1, "b" => 2 })
        end

        it "should allow entries to reference previous entries" do
          _(LiteralExpression.new(text: '{"a": 2, "b": a * 2}').evaluate).must_equal({ "a" => 2, "b" => 4 })
        end

        it "should handle null keys" do
          _(LiteralExpression.new(text: "{ null: 1 }").evaluate).must_equal({ nil => 1 })
        end

        it "should use name keys as text" do
          _(LiteralExpression.new(text: "{a: 1, b: a + 1}").evaluate).must_equal({ "a" => 1, "b" => 2 })
          _(LiteralExpression.new(text: "{a: x > 1}").evaluate(x: 5)).must_equal({ "a" => true })
        end
      end
    end

    describe :arithmetic do
      describe :addition do
        it "should eval addition" do
          _(LiteralExpression.new(text: "1 + 1").evaluate).must_equal 2
        end
      end

      describe :subtraction do
        it "should eval addition" do
          _(LiteralExpression.new(text: "1 - 1").evaluate).must_equal 0
        end
      end

      describe :multiplication do
        it "should eval mulitiplication" do
          _(LiteralExpression.new(text: "2 * 3").evaluate).must_equal 6
        end
      end

      describe :division do
        it "should eval division" do
          _(LiteralExpression.new(text: "6 / 2").evaluate).must_equal 3
        end
      end

      describe :exponentiation do
        it "should eval exponentiation" do
          _(LiteralExpression.new(text: "2 ** 3").evaluate).must_equal 8
        end
      end

      it "should eval brakened arithmetic" do
        _(LiteralExpression.new(text: "2 + (3 + 3)").evaluate).must_equal 8
      end

      it "should handle null operands in addition" do
        _(LiteralExpression.new(text: "1 + null").evaluate).must_be_nil
      end

      it "should handle null operands in subtraction" do
        _(LiteralExpression.new(text: "1 - null").evaluate).must_be_nil
      end

      it "should handle null operands in multiplication" do
        _(LiteralExpression.new(text: "2 * null").evaluate).must_be_nil
      end

      it "should handle null operands in division" do
        _(LiteralExpression.new(text: "6 / null").evaluate).must_be_nil
      end

      it "should handle null operands in exponentiation" do
        _(LiteralExpression.new(text: "2 ** null").evaluate).must_be_nil
      end

      it "should handle missing variables in arithmetic" do
        _(LiteralExpression.new(text: "a - b").evaluate).must_be_nil
      end

      # DMN 1.5 Tables 57 and 59: "if input values are not of the listed types,
      # the result is null."
      describe "mismatched types" do
        let(:variables) do
          {
            s:         "a",
            b:         true,
            n:         2,
            date:      Date.new(2020, 1, 31),
            date_time: DateTime.new(2020, 1, 31, 10, 0, 0),
            time:      TimeOfDay.new(10, 0, 0),
            dur:       ActiveSupport::Duration.parse("P1D"),
            list:      [1],
            ctx:       { a: 1 },
          }
        end

        def evaluate(text)
          LiteralExpression.new(text: text).evaluate(variables)
        end

        it "should return null for invalid addition" do
          ['1 + "a"', '"a" + 1', "1 + true", "true + 1", "true + true", "n + date", "date + n", "time + n",
           "date + date", "date_time + date_time", "time + time", "n + dur", "dur + n", "s + dur", "list + list",
           "ctx + n", '1 + "a" + 2'].each do |text|
            _(evaluate(text)).must_be_nil text
          end
        end

        it "should return null for invalid subtraction" do
          ["1 - s", "s - 1", '"a" - "a"', "1 - b", "b - b", "date - n", "time - n", "n - dur", "dur - n",
           "dur - date", "dur - time", "date - time", "time - date", "time - date_time", "date_time - time",
           "list - list"].each do |text|
            _(evaluate(text)).must_be_nil text
          end
        end

        it "should return null for invalid multiplication" do
          ['2 * "a"', '"a" * 2', "b * 2", "2 * b", "dur * dur", "date * 2", "time * 2", "s * dur", "list * 2"].each do |text|
            _(evaluate(text)).must_be_nil text
          end
        end

        it "should return null for invalid division" do
          ['2 / "a"', '"a" / 2', "b / 2", "2 / b", "2 / dur", "date / 2", "dur / date", "list / 2"].each do |text|
            _(evaluate(text)).must_be_nil text
          end
        end

        it "should return null for invalid exponentiation" do
          ['2 ** "a"', '"a" ** 2', "b ** 2", "2 ** b", "dur ** 2", "2 ** dur", "date ** 2"].each do |text|
            _(evaluate(text)).must_be_nil text
          end
        end

        it "should return null for an exponent outside [-999,999,999..999,999,999]" do
          _(evaluate("2 ** 1000000000")).must_be_nil
          _(evaluate("2 ** -1000000000")).must_be_nil
        end

        it "should return null for zero to a negative power" do
          _(evaluate("0 ** -1")).must_be_nil
        end

        it "should return null for invalid negation" do
          ["-(s)", "-(b)", "-(date)", "-(time)", "-(list)"].each do |text|
            _(evaluate(text)).must_be_nil text
          end
        end
      end

      describe "division by zero" do
        it "should return null" do
          _(LiteralExpression.new(text: "1 / 0").evaluate).must_be_nil
          _(LiteralExpression.new(text: "1.5 / 0").evaluate).must_be_nil
          _(LiteralExpression.new(text: 'duration("P1D") / 0').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'duration("P1D") / duration("PT0S")').evaluate).must_be_nil
        end
      end

      describe "temporal operands" do
        it "should add a duration to a date and time on either side" do
          expected = DateTime.new(2020, 1, 31, 11, 0, 0)
          _(LiteralExpression.new(text: 'date and time("2020-01-31T10:00:00") + duration("PT1H")').evaluate).must_equal expected
          _(LiteralExpression.new(text: 'duration("PT1H") + date and time("2020-01-31T10:00:00")').evaluate).must_equal expected
        end

        it "should add a years and months duration to a date on either side" do
          _(LiteralExpression.new(text: 'date("2020-01-29") + duration("P1M")').evaluate).must_equal Date.new(2020, 2, 29)
          _(LiteralExpression.new(text: 'duration("P1Y1M") + date("2019-01-29")').evaluate).must_equal Date.new(2020, 2, 29)
        end

        # DMN 1.5 section 9.4 (XPath's op:add-yearMonthDuration-to-date), as
        # Camunda: not Table 57's date(year, month, day), which is null.
        it "should take the month's last day when it has no such day" do
          _(LiteralExpression.new(text: 'date("2020-01-31") + duration("P1M")').evaluate).must_equal Date.new(2020, 2, 29)
          _(LiteralExpression.new(text: 'date("2021-01-31") + duration("P1M")').evaluate).must_equal Date.new(2021, 2, 28)
          _(LiteralExpression.new(text: 'date("2024-02-29") + duration("P1Y")').evaluate).must_equal Date.new(2025, 2, 28)
          _(LiteralExpression.new(text: 'string(date and time("2020-03-31T10:00:00") - duration("P1M"))').evaluate).must_equal "2020-02-29T10:00:00"
        end

        it "should subtract a duration from a date" do
          _(LiteralExpression.new(text: 'date("2020-03-01") - duration("P1D")').evaluate).must_equal Date.new(2020, 2, 29)
        end

        it "should subtract dates and dates and times to a duration" do
          _(LiteralExpression.new(text: 'date("2020-01-02") - date("2020-01-01")').evaluate).must_equal Duration.parse("P1D")
          _(LiteralExpression.new(text: 'date and time("2020-01-01T06:30:00Z") - date("2020-01-01")').evaluate).must_equal Duration.parse("PT6H30M")
          _(LiteralExpression.new(text: 'date("2020-01-01") - date and time("2020-01-01T06:00:00Z")').evaluate).must_equal Duration.parse("-PT6H")
          _(LiteralExpression.new(text: '(date("2020-01-02") - date("2020-01-01")) + duration("P1D")').evaluate).must_equal Duration.parse("P2D")
        end

        # A date is at UTC midnight, and only one side has an offset.
        it "should be null subtracting a date and a local date and time" do
          _(LiteralExpression.new(text: 'date and time("2020-01-01T06:30:00") - date("2020-01-01")').evaluate).must_be_nil
        end

        it "should subtract times to a duration" do
          _(LiteralExpression.new(text: 'time("10:00:00") - time("09:00:00")').evaluate).must_equal Duration.parse("PT1H")
          _(LiteralExpression.new(text: 'time("10:00:00.5") - time("10:00:00")').evaluate).must_equal Duration.parse("PT0.5S")
        end

        it "should treat a TimeWithZone as a date and time on either side" do
          timestamp = Time.zone.parse("2020-01-01T01:00:00Z")
          variables = { ts: timestamp }
          _(LiteralExpression.new(text: 'ts - date and time("2020-01-01T00:00:00Z")').evaluate(variables)).must_equal Duration.parse("PT1H")
          _(LiteralExpression.new(text: 'date and time("2020-01-01T00:00:00Z") - ts').evaluate(variables)).must_equal Duration.parse("-PT1H")
          _(LiteralExpression.new(text: 'ts - date("2020-01-01")').evaluate(variables)).must_equal Duration.parse("PT1H")
        end

        it "should keep a date a date when adding a time duration" do
          _(LiteralExpression.new(text: 'date("2020-01-01") + duration("PT1H")').evaluate).must_equal Date.new(2020, 1, 1)
          _(LiteralExpression.new(text: 'date("2020-01-01") + duration("PT25H")').evaluate).must_equal Date.new(2020, 1, 2)
          _(LiteralExpression.new(text: 'date("2020-01-01") - duration("PT1H")').evaluate).must_equal Date.new(2019, 12, 31)
          _(LiteralExpression.new(text: '(date and time("2020-01-01T00:00:00Z") + duration("PT1H")) - date("2020-01-01")').evaluate).must_equal Duration.parse("PT1H")
        end

        it "should multiply and divide durations by numbers" do
          _(LiteralExpression.new(text: 'duration("P1D") * 2').evaluate).must_equal Duration.parse("P2D")
          _(LiteralExpression.new(text: '2 * duration("P1D")').evaluate).must_equal Duration.parse("P2D")
          _(LiteralExpression.new(text: 'duration("P2D") / 2').evaluate).must_equal Duration.parse("P1D")
          _(LiteralExpression.new(text: 'duration("P2D") / duration("P1D")').evaluate).must_equal 2
        end

        it "should negate a duration" do
          _(LiteralExpression.new(text: '-(duration("P1D"))').evaluate).must_equal Duration.parse("-P1D")
        end

        it "should concatenate strings" do
          _(LiteralExpression.new(text: '"a" + "b"').evaluate).must_equal "ab"
        end
      end

      describe "order of operations" do
        it "should evaluate multiplication before addition" do
          _(LiteralExpression.new(text: "2 * 3 + 4").evaluate).must_equal 10
          _(LiteralExpression.new(text: "2 + 3 * 4").evaluate).must_equal 14
        end

        it "should evaluate multiplication before subtraction" do
          _(LiteralExpression.new(text: "2 * 3 - 1").evaluate).must_equal 5
          _(LiteralExpression.new(text: "10 - 2 * 3").evaluate).must_equal 4
        end

        it "should evaluate division before addition" do
          _(LiteralExpression.new(text: "6 / 2 + 1").evaluate).must_equal 4
          _(LiteralExpression.new(text: "2 + 6 / 2").evaluate).must_equal 5
        end

        it "should evaluate exponentiation before addition" do
          _(LiteralExpression.new(text: "2 ** 3 + 1").evaluate).must_equal 9
          _(LiteralExpression.new(text: "1 + 2 ** 3").evaluate).must_equal 9
        end

        it "should evaluate exponentiation before multiplication" do
          _(LiteralExpression.new(text: "2 ** 3 * 2").evaluate).must_equal 16
          _(LiteralExpression.new(text: "2 * 2 ** 3").evaluate).must_equal 16
        end

        it "should respect parentheses overriding precedence" do
          _(LiteralExpression.new(text: "(2 + 3) * 4").evaluate).must_equal 20
          _(LiteralExpression.new(text: "2 * (3 + 4)").evaluate).must_equal 14
        end

        # 1 + 2 ** 3 * 4 - 10 / 2 = 1 + (2**3) * 4 - (10/2) = 1 + 8*4 - 5 = 1 + 32 - 5 = 28
        it "should respect all precedence levels together" do
          _(LiteralExpression.new(text: "1 + 2 ** 3 * 4 - 10 / 2").evaluate).must_equal 28
        end

        it "should evaluate subtraction left-to-right (left-associative)" do
          _(LiteralExpression.new(text: "10 - 3 - 2").evaluate).must_equal 5
          _(LiteralExpression.new(text: "20 - 5 - 3 - 2").evaluate).must_equal 10
        end

        it "should evaluate division left-to-right (left-associative)" do
          _(LiteralExpression.new(text: "24 / 4 / 2").evaluate).must_equal 3
          _(LiteralExpression.new(text: "120 / 6 / 4 / 5").evaluate).must_equal 1
        end

        it "should handle mixed addition and subtraction left-to-right" do
          _(LiteralExpression.new(text: "10 - 3 + 2").evaluate).must_equal 9
          _(LiteralExpression.new(text: "10 + 3 - 2").evaluate).must_equal 11
        end

        it "should handle mixed multiplication and division left-to-right" do
          _(LiteralExpression.new(text: "24 / 4 * 2").evaluate).must_equal 12
          _(LiteralExpression.new(text: "6 * 4 / 8").evaluate).must_equal 3
        end

        # DMN 1.5, the additional syntax rules after the grammar: "like all
        # FEEL infix binary operators, [they] are left associative".
        it "should evaluate exponentiation left-to-right (left-associative)" do
          # 2 ** 3 ** 2 = (2 ** 3) ** 2 = 8 ** 2 = 64
          _(LiteralExpression.new(text: "2 ** 3 ** 2").evaluate).must_equal 64
          _(LiteralExpression.new(text: "3 ** 4 ** 5").evaluate).must_equal 3_486_784_401
        end

        it "should negate before exponentiation, so -4 ** 2 is 16" do
          _(LiteralExpression.new(text: "-4 ** 2").evaluate).must_equal 16
          _(LiteralExpression.new(text: "-x ** 2").evaluate(x: 4)).must_equal 16
        end
      end
    end

    describe :comparison do
      it "should parse equal to" do
        _(LiteralExpression.new(text: "1 = 1").evaluate).must_equal true
        _(LiteralExpression.new(text: "1 = 2").evaluate).must_equal false
      end

      it "should parse not equal to" do
        _(LiteralExpression.new(text: "1 != 2").evaluate).must_equal true
        _(LiteralExpression.new(text: "1 != 1").evaluate).must_equal false
      end

      it "should parse less than" do
        _(LiteralExpression.new(text: "1 < 2").evaluate).must_equal true
        _(LiteralExpression.new(text: "1 < 1").evaluate).must_equal false
      end

      it "should parse less than or equal to" do
        _(LiteralExpression.new(text: "1 <= 2").evaluate).must_equal true
        _(LiteralExpression.new(text: "3 <= 2").evaluate).must_equal false
      end

      it "should parse greater than" do
        _(LiteralExpression.new(text: "2 > 1").evaluate).must_equal true
        _(LiteralExpression.new(text: "2 > 2").evaluate).must_equal false
      end

      it "should parse greater than or equal to" do
        _(LiteralExpression.new(text: "2 >= 1").evaluate).must_equal true
        _(LiteralExpression.new(text: "2 >= 3").evaluate).must_equal false
      end

      it "should compare against null" do
        _(LiteralExpression.new(text: "null = null").evaluate).must_equal true
        _(LiteralExpression.new(text: "1 = null").evaluate).must_equal false
      end

      it "should handle null operands in ordering comparisons" do
        _(LiteralExpression.new(text: "1 < null").evaluate).must_be_nil
        _(LiteralExpression.new(text: "null < 1").evaluate).must_be_nil
        _(LiteralExpression.new(text: "1 <= null").evaluate).must_be_nil
        _(LiteralExpression.new(text: "1 > null").evaluate).must_be_nil
        _(LiteralExpression.new(text: "1 >= null").evaluate).must_be_nil
      end

      it "should handle missing variables in comparisons" do
        _(LiteralExpression.new(text: "a < b").evaluate).must_be_nil
      end
    end

    describe :validity do
      it "should know when invalid and raise error instead of evaluating" do
        expression = LiteralExpression.new(text: nil)
        _(expression).wont_be :valid?
        _(-> { expression.validate! }).must_raise FEEL::LiteralExpression::Invalid
        _(-> { expression.evaluate }).must_raise FEEL::LiteralExpression::Invalid
      end

      it "should reject an empty backtick name" do
        _(LiteralExpression.new(text: "``")).wont_be :valid?
        _(LiteralExpression.new(text: "`a b`").evaluate("a b": 1)).must_equal 1
      end

      it "should raise a FEEL::SyntaxError with the parse message for unparseable text" do
        error = _(-> { LiteralExpression.new(text: "foo +").evaluate }).must_raise FEEL::SyntaxError
        _(error.message).must_equal 'Invalid expression "foo +": unexpected end at line 1, column 6'
        _([error.line, error.column, error.position]).must_equal [1, 6, 5]
      end

      it "should say where text stops making sense, and why" do
        {
          "sum([1, 2)"          => ['expected "]", got ")"', 1, 10],
          "1 +\n  * 2"          => ['unexpected "* 2"', 2, 3],
          "price * (quantity +" => ["unexpected end", 1, 20],
        }.each do |text, (reason, line, column)|
          error = _ { FEEL.evaluate(text) }.must_raise FEEL::SyntaxError
          _(error.message).must_equal "Invalid expression #{text.inspect}: #{reason} at line #{line}, column #{column}"
          _([error.line, error.column]).must_equal [line, column]
        end
        _(_ { FEEL.test(1, "> > 2") }.must_raise(FEEL::SyntaxError).message).must_equal %(Invalid unary test "> > 2": unexpected "> 2" at line 1, column 3)
      end

      it "should say where unclosed brackets end, at once" do
        # Parslet's failure causes share their branches: walked down every
        # path, these took minutes.
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        ["(((1 + 2)", "(" * 22, "{a: " * 8 + "1", "[" * 25 + "1"].each do |text|
          _(_ { FEEL.evaluate(text) }.must_raise(FEEL::SyntaxError).message).must_match(/unexpected end at line 1, column #{text.length + 1}\z/)
        end
        _(_ { FEEL.test(1, "(((> 5") }.must_raise(FEEL::SyntaxError).message).must_match(/unexpected end/)
        _(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).must_be :<, 2
      end
    end

    describe :qualified_name do
      it "should evaluate an identifier from the context" do
        _(LiteralExpression.new(text: "name").evaluate(name: "John")).must_equal("John")
      end

      it "should evaluate nested identifiers" do
        _(LiteralExpression.new(text: "person.name").evaluate(person: { name: "John" })).must_equal("John")
      end

      it "should evaluate identifiers with extra spaces" do
        _(LiteralExpression.new(text: " person.name ").evaluate(person: { name: "John" })).must_equal("John")
      end

      it "should access falsy hash values" do
        _(LiteralExpression.new(text: "data.active").evaluate(data: { active: false })).must_equal false
      end

      it "should map a path over a list of contexts" do
        _(LiteralExpression.new(text: "items.weight").evaluate(items: [{ weight: 1 }, { weight: 2 }])).must_equal [1, 2]
      end

      describe :missing_identifiers do
        it "should return nil with simple identifier" do
          _(LiteralExpression.new(text: "name").evaluate).must_be_nil
        end

        it "should return nil with qualified identifier" do
          _(LiteralExpression.new(text: "person.name").evaluate({ person: {} })).must_be_nil
        end

        it "should return nil with missing parent in qualified identifier" do
          _(LiteralExpression.new(text: "person.name").evaluate).must_be_nil
        end

        describe :strict do
          before do
            FEEL.configure do |config|
              config.strict = true
            end
          end

          it "should raise EvaluationError with simple identifier" do
            error = assert_raises(EvaluationError) do
              LiteralExpression.new(text: "name").evaluate
            end
            _(error.message).must_equal "Identifier name not found."
          end

          it "should raise EvaluationError with qualified identifier" do
            error = assert_raises(EvaluationError) do
              _(LiteralExpression.new(text: "person.name").evaluate({ person: {} })).must_be_nil
            end
            _(error.message).must_equal "Identifier person.name not found."
          end

          it "should return nil with missing parent in qualified identifier" do
            error = assert_raises(EvaluationError) do
              _(LiteralExpression.new(text: "person.name").evaluate).must_be_nil
            end
            _(error.message).must_equal "Identifier person.name not found."
          end

          it "should return provide helpful did you mean hint" do
            error = assert_raises(EvaluationError) do
              _(LiteralExpression.new(text: "person.agx").evaluate({ "person": { "name": "Bob", "age": 32 } })).must_be_nil
            end
            _(error.message).must_equal "Identifier person.agx not found. Did you mean person.age?"
          end

          after do
            FEEL.configure do |config|
              config.strict = false
            end
          end
        end
      end
    end

    describe :path_expression do
      # Path expressions (DMN 1.5 rule 2.g) bind tighter than instance of (2.f).
      it "should test the type of a path with instance of" do
        _(LiteralExpression.new(text: "{a: 1}.a instance of number").evaluate).must_equal true
        _(LiteralExpression.new(text: "(x).a instance of string").evaluate(x: { a: 1 })).must_equal false
        _(LiteralExpression.new(text: "[{a: 1}, {a: 2}].a instance of list<number>").evaluate).must_equal true
      end

      it "should select an entry from a context literal" do
        _(LiteralExpression.new(text: "{a: 1}.a").evaluate).must_equal 1
        _(LiteralExpression.new(text: "{a: 1} . a").evaluate).must_equal 1
        _(LiteralExpression.new(text: "{order total: 3}.order total").evaluate).must_equal 3
        _(LiteralExpression.new(text: "{`x y`: 3}.`x y`").evaluate).must_equal 3
      end

      it "should chain paths" do
        _(LiteralExpression.new(text: "{a: {b: {c: 3}}}.a.b.c").evaluate).must_equal 3
      end

      # DMN 1.5 section 10.3.2.5
      it "should map a path over a list of contexts" do
        _(LiteralExpression.new(text: "[{x: 1, y: 2}, {x: 2, y: 3}].y").evaluate).must_equal [2, 3]
        _(LiteralExpression.new(text: "[{x: 1, y: 2}, {x: 2}].y").evaluate).must_equal [2, nil]
        _(LiteralExpression.new(text: "{a: [{b: 1}, {b: 2}]}.a.b").evaluate).must_equal [1, 2]
      end

      it "should select from a parenthesized expression" do
        _(LiteralExpression.new(text: "(x).a").evaluate(x: { a: 5 })).must_equal 5
        _(LiteralExpression.new(text: "(if c then {a: 1} else {a: 2}).a").evaluate(c: false)).must_equal 2
      end

      it "should select from a function invocation result" do
        FEEL.config.functions = { "f" => proc { |x| { a: { b: x } } } }
        _(LiteralExpression.new(text: "f(3).a.b").evaluate).must_equal 3
        _(LiteralExpression.new(text: "f(3).a").evaluate).must_equal({ "b" => 3 })
      ensure
        FEEL.config.functions = {}
      end

      it "should select from a date literal" do
        _(LiteralExpression.new(text: '@"2020-03-04".month').evaluate).must_equal 3
      end

      it "should bind tighter than arithmetic and comparison" do
        _(LiteralExpression.new(text: "{a: 2}.a * 3 + {b: 1}.b").evaluate).must_equal 7
        _(LiteralExpression.new(text: "2 ** {a: 2}.a").evaluate).must_equal 4
        _(LiteralExpression.new(text: "{a: 1}.a = 1").evaluate).must_equal true
        _(LiteralExpression.new(text: "{a: true}.a and false").evaluate).must_equal false
      end

      it "should iterate over a path" do
        _(LiteralExpression.new(text: "for x in [{a: 1}, {a: 2}].a return x * 2").evaluate).must_equal [2, 4]
        _(LiteralExpression.new(text: "x in [{a: 1}, {a: 2}].a").evaluate(x: 2)).must_equal true
      end

      it "should return null for a missing entry" do
        _(LiteralExpression.new(text: "{a: 1}.b").evaluate).must_be_nil
        _(LiteralExpression.new(text: "(x).a.b").evaluate(x: {})).must_be_nil
      end

      it "should return null for a missing entry in strict mode" do
        FEEL.config.strict = true
        _(LiteralExpression.new(text: "{a: 1}.b").evaluate).must_be_nil
      ensure
        FEEL.config.strict = false
      end

      it "should not read decimals or ranges as paths" do
        _(LiteralExpression.new(text: "1.5 + {a: 0.5}.a").evaluate).must_equal 2.0
        _(LiteralExpression.new(text: "for i in 1..3 return i").evaluate).must_equal [1, 2, 3]
        _(LiteralExpression.new(text: "x in [1..10]").evaluate(x: 3)).must_equal true
        _(LiteralExpression.new(text: "x in (1..10)").evaluate(x: 10)).must_equal false
        _(FEEL.test(3, "[1..5]")).must_equal true
        _(FEEL.test(1, "{a: 1}.a, 2")).must_equal true
      end
    end

    describe :function_invocation do
      it "should invoke a function" do
        FEEL.config.functions = { "rev" => proc { |str| str.reverse } }
        _(LiteralExpression.new(text: 'rev("Hello World")').evaluate).must_equal "dlroW olleH"
      end

      it "should parse single parameter" do
        FEEL.config.functions = { "rev" => proc { |str| str.reverse } }
        _(LiteralExpression.new(text: 'rev("Hello World")').evaluate).must_equal "dlroW olleH"
      end

      it "should reference variables in the context" do
        FEEL.config.functions = { "greet" => proc { |name| "Hi #{name}" } }
        _(LiteralExpression.new(text: "greet(name)").evaluate(name: "Eric")).must_equal "Hi Eric"
      end

      it "should parse multiple parameters" do
        # Note: also works passing functions as variables
        _(LiteralExpression.new(text: "plus(1, 2)").evaluate(plus: proc { |x, y| x + y })).must_equal 3
      end

      describe "with keywords in the name" do
        after { FEEL.config.functions = {} }

        it "should invoke a configured function whose name contains keywords" do
          FEEL.config.functions = { "salt and pepper" => proc { |x| "#{x}!" } }
          _(LiteralExpression.new(text: 'salt and pepper("hi")').evaluate).must_equal "hi!"
          _(LiteralExpression.new(text: 'salt and pepper(x) = "a!" and y').evaluate(x: "a", y: true)).must_equal true
        end

        it "should prefer the longest matching name" do
          FEEL.config.functions = {
            "in or out"         => proc { "short" },
            "in or out of here" => proc { "long" },
          }
          _(LiteralExpression.new(text: "in or out of here()").evaluate).must_equal "long"
          _(LiteralExpression.new(text: "in or out()").evaluate).must_equal "short"
        end

        it "should pick up functions configured after an earlier parse" do
          # Unknown, it reads as `is it` in `stock()`.
          _(LiteralExpression.new(text: "is it in stock()").evaluate("is it": 1)).must_equal false
          FEEL.config.functions = { "is it in stock" => proc { true } }
          _(LiteralExpression.new(text: "is it in stock()").evaluate("is it": 1)).must_equal true
        end

        it "should keep ending other names at keywords" do
          FEEL.config.functions = { "salt and pepper" => proc { |x| x } }
          _(LiteralExpression.new(text: "salt and spice").evaluate(salt: true, spice: false)).must_equal false
          _(LiteralExpression.new(text: "a and b").evaluate(a: true, b: false)).must_equal false
        end

        it "should only match the function name when it is called" do
          FEEL.config.functions = { "a or b" => proc { 1 } }
          _(LiteralExpression.new(text: "a or b").evaluate(a: true, b: false)).must_equal true
          _(LiteralExpression.new(text: "a or b()").evaluate).must_equal 1
        end
      end

      describe :missing_functions do
        it "should invoke a function" do
          FEEL.config.functions = { "test" => proc { "Hi" } }
          _(LiteralExpression.new(text: "testy()").evaluate).must_be_nil
        end

        describe :strict do
          before do
            FEEL.configure do |config|
              config.strict = true
            end
          end

          it "should return provide helpful did you mean hint" do
            error = assert_raises(EvaluationError) do
              FEEL.config.functions = { "test" => proc { "Hi" } }
              LiteralExpression.new(text: "testy()").evaluate
            end
            _(error.message).must_equal "Identifier testy not found. Did you mean test?"
          end

          after do
            FEEL.configure do |config|
              config.strict = false
            end
          end
        end
      end
    end

    describe :if_expression do
      it "should parse if expressions" do
        _(LiteralExpression.new(text: 'if (20 - (10 * 2)) > 0 then "Yes" else "No"').evaluate).must_equal "No"
      end

      it "should return else when evaluating null" do
        # NOTE: If the condition c doesn't evaluate to a boolean value (e.g. null), it executes the expression b
        _(LiteralExpression.new(text: 'if null then "low" else "high"').evaluate).must_equal "high"
      end

      it "should parse if expressions" do
        _(LiteralExpression.new(text: 'if true then "Eric" else "Dave"').evaluate(cool: true)).must_equal("Eric")
      end

      it "should parse if expressions" do
        _(LiteralExpression.new(text: 'if age >= 18 then "adult" else "minor"').evaluate(age: 18)).must_equal("adult")
        _(LiteralExpression.new(text: 'if true then "Eric" else "Eli"').evaluate).must_equal("Eric")
        _(LiteralExpression.new(text: 'if condition then "Eric" else "Eli"').evaluate(condition: true)).must_equal("Eric")
      end

      it "should end variable names at keywords" do
        _(LiteralExpression.new(text: "if a and b then 1 else 2").evaluate(a: true, b: true)).must_equal 1
        _(LiteralExpression.new(text: "if a and b then 1 else 2").evaluate(a: true, b: false)).must_equal 2
      end

      it "should be allowed on the right of a comparison" do
        _(LiteralExpression.new(text: "x = if true then 1 else 2").evaluate(x: 1)).must_equal true
        _(LiteralExpression.new(text: "x = if false then 1 else 2").evaluate(x: 1)).must_equal false
      end
    end

    describe :for_expression do
      it "should iterate over a list" do
        _(LiteralExpression.new(text: "for i in [1, 2, 3] return i * i").evaluate).must_equal [1, 4, 9]
      end

      it "should iterate over a range" do
        _(LiteralExpression.new(text: "for i in 1..3 return i * i").evaluate).must_equal [1, 4, 9]
      end

      # feel-scala: https://github.com/camunda/feel-scala/blob/main/src/test/scala/org/camunda/feel/impl/interpreter/InterpreterListExpressionTest.scala
      it "should iterate over a range with variable endpoints" do
        _(LiteralExpression.new(text: "for x in 1..n return x * 2").evaluate(n: 3)).must_equal [2, 4, 6]
      end

      # feelin: https://github.com/nikku/feelin/blob/main/test/interpreter-spec.js
      it "should iterate over a range with function call endpoints" do
        _(LiteralExpression.new(text: "for x in 1..count(items) return x").evaluate(items: [10, 20, 30], count: ->(l) { l.length })).must_equal [1, 2, 3]
      end

      it "should iterate over multiple lists" do
        _(LiteralExpression.new(text: "for i in [1,2,3], j in [1,2,3] return i*j").evaluate).must_equal [1, 2, 3, 2, 4, 6, 3, 6, 9]
      end

      it "should use variables from context" do
        _(LiteralExpression.new(text: "for x in items return x + 1").evaluate(items: [10, 20, 30])).must_equal [11, 21, 31]
      end

      # DMN 1.5 spec, Section 10.3.2.14; Camunda docs: https://docs.camunda.io/docs/components/modeler/feel/language-guide/feel-control-flow/
      it "should iterate descending ranges" do
        _(LiteralExpression.new(text: "for i in 3..1 return i").evaluate).must_equal [3, 2, 1]
      end

      # feelin tests: https://github.com/nikku/feelin/blob/98dd2dbc/test/interpreter-spec.js
      it "should allow later iterators to reference earlier variables" do
        _(LiteralExpression.new(text: "for x in [[1,2],[3,4]], y in x return y").evaluate).must_equal [1, 2, 3, 4]
      end

      # feelin tests: https://github.com/nikku/feelin/blob/98dd2dbc/test/interpreter-spec.js
      it "should return nil when iterating over null" do
        _(LiteralExpression.new(text: "for i in items return i").evaluate(items: nil)).must_be_nil
      end

      # DMN 1.2+ spec, Section 10.3.2.14; Camunda docs: https://docs.camunda.io/docs/components/modeler/feel/language-guide/feel-control-flow/
      it "should provide partial accumulator" do
        _(LiteralExpression.new(text: "for i in [1,2,3,4] return i + count(partial)").evaluate(count: ->(l) { l.length })).must_equal [1, 3, 5, 7]
      end

      # DMN 1.2+ spec, Section 10.3.2.14: with two iterators, r4 sees partial [r1, r2, r3].
      it "should accumulate partial across all iterators" do
        _(LiteralExpression.new(text: "for i in [1,2], j in [1,2] return count(partial)").evaluate(count: ->(l) { l.length })).must_equal [0, 1, 2, 3]
      end

      it "should return nil when an inner list is null" do
        _(LiteralExpression.new(text: "for i in [1,2], j in ys return j").evaluate(ys: nil)).must_be_nil
      end

      # DMN 1.5 spec, Section 10.3.2.9.4 lists where a value converts to a singleton
      # list, and a for iteration context isn't one.
      # feelin: https://github.com/nikku/feelin/blob/main/test/interpreter-spec.js
      # feel-scala: https://github.com/camunda/feel-scala/blob/main/src/test/scala/org/camunda/feel/impl/interpreter/InterpreterListExpressionTest.scala
      it "should return nil for a single value instead of a list" do
        _(LiteralExpression.new(text: "for x in n return x").evaluate(n: 3)).must_be_nil
      end

      # DMN 1.5 spec, Section 10.3.2.14: ranges of dates step by one day, up or down.
      it "should iterate date ranges" do
        _(LiteralExpression.new(text: "for d in a..b return d").evaluate(a: Date.new(2021, 1, 30), b: Date.new(2021, 2, 1)))
          .must_equal [Date.new(2021, 1, 30), Date.new(2021, 1, 31), Date.new(2021, 2, 1)]
        _(LiteralExpression.new(text: "for d in b..a return d").evaluate(a: Date.new(2021, 1, 31), b: Date.new(2021, 2, 1)))
          .must_equal [Date.new(2021, 2, 1), Date.new(2021, 1, 31)]
        _(LiteralExpression.new(text: "for d in a..3 return d").evaluate(a: Date.new(2021, 1, 31))).must_be_nil
      end

      it "should return nil for a range with non-integer endpoints" do
        _(LiteralExpression.new(text: "for x in 1.5..3 return x").evaluate).must_be_nil
        _(LiteralExpression.new(text: "for x in 1.0..2 return x").evaluate).must_equal [1, 2]
      end

      it "should allow multi-word names" do
        _(LiteralExpression.new(text: "for i in 1..max count return i").evaluate("max count": 2)).must_equal [1, 2]
        _(LiteralExpression.new(text: "for line item in items return line item * 2").evaluate(items: [1, 2])).must_equal [2, 4]
      end
    end

    describe :quantified_expression do
      it "should eval some with match" do
        _(LiteralExpression.new(text: "some i in [1, 2, 3] satisfies i > 2").evaluate).must_equal true
      end

      it "should eval some with no match" do
        _(LiteralExpression.new(text: "some i in [1, 2, 3] satisfies i > 4").evaluate).must_equal false
      end

      it "should eval every with all matching" do
        _(LiteralExpression.new(text: "every i in [1, 2, 3] satisfies i > 0").evaluate).must_equal true
      end

      it "should eval every with not all matching" do
        _(LiteralExpression.new(text: "every i in [1, 2, 3] satisfies i > 1").evaluate).must_equal false
      end

      it "should use variables from context" do
        _(LiteralExpression.new(text: "some x in items satisfies x > threshold").evaluate(items: [1, 5, 10], threshold: 7)).must_equal true
      end

      it "should support multiple iterators" do
        _(LiteralExpression.new(text: "some x in [1,2,3], y in [2,3,4] satisfies x + y = 3").evaluate).must_equal true
      end

      # DMN 1.2 spec, Table 44 rule 48: some is chained or, every is chained and.
      # Table 45 (Table 50 in 1.3+): or/and use three-valued logic.
      it "should propagate null with some (three-valued or)" do
        _(LiteralExpression.new(text: "some x in [1, null, 5] satisfies x > 3").evaluate).must_equal true
        _(LiteralExpression.new(text: "some x in [1, null, 2] satisfies x > 3").evaluate).must_be_nil
      end

      it "should propagate null with every (three-valued and)" do
        _(LiteralExpression.new(text: "every x in [1, null, 5] satisfies x > 0").evaluate).must_be_nil
        _(LiteralExpression.new(text: "every x in [1, null, -1] satisfies x > 0").evaluate).must_equal false
      end

      # feelin: https://github.com/nikku/feelin/blob/main/test/interpreter-spec.js
      it "should return nil for null list" do
        _(LiteralExpression.new(text: "some x in items satisfies x > 0").evaluate(items: nil)).must_be_nil
        _(LiteralExpression.new(text: "every x in items satisfies x > 0").evaluate(items: nil)).must_be_nil
      end

      it "should return nil for non-list scalar input" do
        _(LiteralExpression.new(text: "some x in items satisfies x > 0").evaluate(items: 2)).must_be_nil
      end

      it "should allow multi-word names" do
        _(LiteralExpression.new(text: "some x in order items satisfies x > 2").evaluate("order items": [1, 3])).must_equal true
      end
    end

    describe :in_expression do
      it "should test closed interval" do
        _(LiteralExpression.new(text: "1 in [1..10]").evaluate).must_equal true
        _(LiteralExpression.new(text: "10 in [1..10]").evaluate).must_equal true
        _(LiteralExpression.new(text: "0 in [1..10]").evaluate).must_equal false
        _(LiteralExpression.new(text: "11 in [1..10]").evaluate).must_equal false
      end

      it "should test open interval boundaries" do
        _(LiteralExpression.new(text: "1 in (1..10]").evaluate).must_equal false
        _(LiteralExpression.new(text: "10 in [1..10)").evaluate).must_equal false
        _(LiteralExpression.new(text: "2 in (1..10]").evaluate).must_equal true
        _(LiteralExpression.new(text: "9 in [1..10)").evaluate).must_equal true
      end

      it "should test fully open interval" do
        _(LiteralExpression.new(text: "5 in (1..10)").evaluate).must_equal true
        _(LiteralExpression.new(text: "1 in (1..10)").evaluate).must_equal false
        _(LiteralExpression.new(text: "10 in (1..10)").evaluate).must_equal false
      end

      it "should test equality" do
        _(LiteralExpression.new(text: "5 in 5").evaluate).must_equal true
        _(LiteralExpression.new(text: "5 in 6").evaluate).must_equal false
      end

      # feelin: https://github.com/nikku/feelin/blob/main/test/interpreter-spec.js
      it "should test unary comparison" do
        _(LiteralExpression.new(text: "5 in > 3").evaluate).must_equal true
        _(LiteralExpression.new(text: "5 in < 3").evaluate).must_equal false
        _(LiteralExpression.new(text: "5 in >= 5").evaluate).must_equal true
        _(LiteralExpression.new(text: "5 in <= 5").evaluate).must_equal true
      end

      # feelin: https://github.com/nikku/feelin/blob/main/test/interpreter-spec.js
      it "should test parenthesized positive unary tests (or semantics)" do
        _(LiteralExpression.new(text: "5 in (1, 2, 5)").evaluate).must_equal true
        _(LiteralExpression.new(text: "5 in (1, 2, 3)").evaluate).must_equal false
        _(LiteralExpression.new(text: "5 in (> 0, < 10)").evaluate).must_equal true
      end

      it "should use variables" do
        _(LiteralExpression.new(text: "x in [1..10]").evaluate(x: 5)).must_equal true
        _(LiteralExpression.new(text: "x in [1..10]").evaluate(x: 15)).must_equal false
      end

      it "should work with conjunction" do
        _(LiteralExpression.new(text: "x in [1..10] and y > 5").evaluate(x: 5, y: 10)).must_equal true
        _(LiteralExpression.new(text: "x in [1..10] and y > 5").evaluate(x: 5, y: 3)).must_equal false
      end

      # feel-scala: https://github.com/camunda/feel-scala/blob/main/src/test/scala/org/camunda/feel/impl/interpreter/InterpreterNumberExpressionTest.scala
      it "should return nil for null left side" do
        _(LiteralExpression.new(text: "x in [1..10]").evaluate(x: nil)).must_be_nil
      end

      # DMN 1.3+ grammar rule 49.d, treated as an `or` of the tests (Table 55).
      it "should take a bracketed if, for or quantifier as an operand of arithmetic" do
        _(FEEL.evaluate("1 + (if true then 1 else 2)")).must_equal 2
        _(FEEL.evaluate("(if false then 1 else 2) * 3")).must_equal 6
        _(FEEL.evaluate("-(if true then 1 else 2) + 10")).must_equal 9
        _(FEEL.evaluate("(for x in [1, 2] return x)[2] ** 2")).must_equal 4
        _(FEEL.evaluate("2 * (some x in [1] satisfies x > 0)")).must_be_nil # a boolean isn't a number
      end

      it "should combine a parenthesized test list with three-valued or" do
        _(LiteralExpression.new(text: "5 in < x").evaluate(x: nil)).must_be_nil
        _(LiteralExpression.new(text: "5 in (< x)").evaluate(x: nil)).must_be_nil
        _(LiteralExpression.new(text: "x in (y, z)").evaluate(x: 1, y: nil, z: 2)).must_equal false
        _(LiteralExpression.new(text: "x in (< y, 1)").evaluate(x: 1, y: nil)).must_equal true
        _(LiteralExpression.new(text: "x in (< y, 2)").evaluate(x: 1, y: nil)).must_be_nil
      end

      it "should leave decision-table unary tests treating null comparisons as no match" do
        _(UnaryTests.new(text: "< x").test(5, x: nil)).must_equal false
      end

      it "should test list membership" do
        _(LiteralExpression.new(text: "x in [1, 2, 3]").evaluate(x: 2)).must_equal true
        _(LiteralExpression.new(text: "x in [1, 2, 3]").evaluate(x: 4)).must_equal false
        _(LiteralExpression.new(text: "x in y").evaluate(x: 2, y: [1, 2])).must_equal true
        _(LiteralExpression.new(text: "x in y").evaluate(x: 3, y: [1, 2])).must_equal false
      end

      it "should allow multi-word names" do
        _(LiteralExpression.new(text: "order total in [1..10]").evaluate("order total": 5)).must_equal true
      end
    end

    # DMN 1.5 grammar rules 51-52 and Table 61; conformance per Section 10.3.2.9.
    describe :instance_of do
      def instance_of(text, **variables)
        LiteralExpression.new(text: text).evaluate(variables)
      end

      it "should give Table 61's results" do
        _(instance_of("[123] instance of list<number>")).must_equal true
        _(instance_of('"abc" instance of string')).must_equal true
        _(instance_of("123 instance of string")).must_equal false
        _(instance_of("123 instance of list")).must_be_nil
      end

      it "should check primitive types" do
        _(instance_of("x instance of number", x: 1.5)).must_equal true
        _(instance_of("x instance of boolean", x: false)).must_equal true
        _(instance_of("x instance of boolean", x: 0)).must_equal false
        _(instance_of('date("2024-01-02") instance of date')).must_equal true
        _(instance_of('time("10:00:00") instance of time')).must_equal true
      end

      it "should not count durations as numbers" do
        _(instance_of('duration("P1D") instance of number')).must_equal false
        _(instance_of('[duration("P1D")] instance of list<number>')).must_equal false
        _(instance_of("x instance of number", x: 5.minutes)).must_equal false
      end

      it "should keep date and date and time apart" do
        _(instance_of('@"2024-01-02T10:00:00" instance of date and time')).must_equal true
        _(instance_of('@"2024-01-02T10:00:00" instance of date')).must_equal false
        _(instance_of('date("2024-01-02") instance of date and time')).must_equal false
      end

      it "should count a Rails timestamp as a date and time" do
        timestamp = Time.utc(2024, 1, 2, 10).in_time_zone("UTC")
        _(instance_of("x instance of date and time", x: timestamp)).must_equal true
        _(instance_of("x instance of time", x: timestamp)).must_equal false
      end

      it "should tell the two duration types apart" do
        _(instance_of('duration("P1Y2M") instance of years and months duration')).must_equal true
        _(instance_of('duration("P1DT2H") instance of days and time duration')).must_equal true
        _(instance_of('duration("P1Y") instance of days and time duration')).must_equal false
      end

      it "should count a long date difference as a days and time duration" do
        difference = '(date("2024-03-01") - date("2024-01-01"))'
        _(instance_of("#{difference} instance of days and time duration")).must_equal true
        _(instance_of("#{difference} instance of years and months duration")).must_equal false
        _(instance_of("#{difference} = duration(\"P60D\")")).must_equal true
      end

      it "should keep a divided duration's type" do
        _(instance_of('(duration("P1Y") / 2) instance of years and months duration')).must_equal true
        _(instance_of('(duration("P1Y") / 2) instance of days and time duration')).must_equal false
        _(instance_of('(duration("P1D") / 2) instance of days and time duration')).must_equal true
        _(instance_of('duration("P1Y") / 2 = duration("P6M")')).must_equal true
        _(instance_of('duration("PT1S") / 2 = duration("PT0.5S")')).must_equal true
      end

      it "should only count null as an instance of Null" do
        _(instance_of("null instance of Null")).must_equal true
        _(instance_of("null instance of number")).must_equal false
        _(instance_of("null instance of Any")).must_equal false
        _(instance_of("1 instance of Any")).must_equal true
      end

      it "should give null for types it can't resolve" do
        _(instance_of("x instance of Missing", x: 1)).must_be_nil
        _(instance_of("[1] instance of list<Missing>")).must_be_nil
      end

      it "should check list elements, allowing null" do
        _(instance_of('[1, "a"] instance of list<number>')).must_equal false
        _(instance_of("[1, null] instance of list<number>")).must_equal true
        _(instance_of("[] instance of list<string>")).must_equal true
        _(instance_of("[[1], [2]] instance of list<list<number>>")).must_equal true
      end

      it "should check context entries, allowing extra ones" do
        _(instance_of('{a: 1, b: "x"} instance of context<a: number>')).must_equal true
        _(instance_of("{a: 1} instance of context<a: number, b: string>")).must_equal false
        _(instance_of('{a: "1"} instance of context<a: number>')).must_equal false
      end

      it "should check range endpoints" do
        _(instance_of("r instance of range<number>", r: (1..10))).must_equal true
        _(instance_of("r instance of range<string>", r: (1..10))).must_equal false
      end

      # FEEL has no function values, so only a Ruby Proc conforms, whatever
      # the signature.
      it "should check function types" do
        _(instance_of("f instance of function<number>->number", f: ->(n) { n })).must_equal true
        _(instance_of("f instance of function<>->Any", f: -> {})).must_equal true
        _(instance_of("1 instance of function<number, string>->number")).must_equal false
      end

      # DMN 1.5 grammar rule 2: instance of (2.f) binds tighter than arithmetic
      # negation (2.e), and negating a boolean is null.
      it "should bind tighter than negation" do
        _(instance_of("-(1) instance of number")).must_be_nil
      end

      it "should combine with other operators" do
        _(instance_of("x instance of number and y instance of string", x: 1, y: "a")).must_equal true
        _(instance_of('if x instance of number then "n" else "other"', x: 3)).must_equal "n"
        _(instance_of("(1 + 2) instance of number")).must_equal true
        _(instance_of('some v in [1, "a"] satisfies v instance of string')).must_equal true
      end
    end

    describe :conjunction do
      it "should eval basic conjunction" do
        _(LiteralExpression.new(text: "true and true").evaluate).must_equal true
        _(LiteralExpression.new(text: "true and false").evaluate).must_equal false
        _(LiteralExpression.new(text: "false and true").evaluate).must_equal false
        _(LiteralExpression.new(text: "false and false").evaluate).must_equal false
      end

      it "should eval three-valued conjunction with null" do
        _(LiteralExpression.new(text: "true and null").evaluate).must_be_nil
        _(LiteralExpression.new(text: "null and true").evaluate).must_be_nil
        _(LiteralExpression.new(text: "false and null").evaluate).must_equal false
        _(LiteralExpression.new(text: "null and false").evaluate).must_equal false
        _(LiteralExpression.new(text: "null and null").evaluate).must_be_nil
      end

      it "should eval chained conjunction" do
        _(LiteralExpression.new(text: "true and false and null").evaluate).must_equal false
        _(LiteralExpression.new(text: "true and null and true").evaluate).must_be_nil
      end
    end

    describe :disjunction do
      it "should eval basic disjunction" do
        _(LiteralExpression.new(text: "true or true").evaluate).must_equal true
        _(LiteralExpression.new(text: "true or false").evaluate).must_equal true
        _(LiteralExpression.new(text: "false or true").evaluate).must_equal true
        _(LiteralExpression.new(text: "false or false").evaluate).must_equal false
      end

      it "should eval three-valued disjunction with null" do
        _(LiteralExpression.new(text: "true or null").evaluate).must_equal true
        _(LiteralExpression.new(text: "null or true").evaluate).must_equal true
        _(LiteralExpression.new(text: "false or null").evaluate).must_be_nil
        _(LiteralExpression.new(text: "null or false").evaluate).must_be_nil
        _(LiteralExpression.new(text: "null or null").evaluate).must_be_nil
      end

      it "should eval chained disjunction" do
        _(LiteralExpression.new(text: "true or false or null").evaluate).must_equal true
        _(LiteralExpression.new(text: "false or null or false").evaluate).must_be_nil
      end
    end

    describe :conjunction_disjunction_precedence do
      # DMN 1.3+ spec, Table 50 (Table 45 in 1.2), "Semantics of conjunction and disjunction":
      # an operand that isn't true or false ("otherwise") is treated like null.
      it "should treat non-boolean operands as null" do
        _(LiteralExpression.new(text: "5 and true").evaluate).must_be_nil
        _(LiteralExpression.new(text: "5 and false").evaluate).must_equal false
        _(LiteralExpression.new(text: '"x" or false').evaluate).must_be_nil
        _(LiteralExpression.new(text: '"x" or true').evaluate).must_equal true
      end

      it "should bind and tighter than or" do
        _(LiteralExpression.new(text: "true or false and false").evaluate).must_equal true
      end

      it "should respect parentheses overriding precedence" do
        _(LiteralExpression.new(text: "(true or false) and false").evaluate).must_equal false
      end

      it "should work with comparison operands" do
        _(LiteralExpression.new(text: "x > 1 and x < 10").evaluate(x: 5)).must_equal true
        _(LiteralExpression.new(text: "x > 1 and x < 10").evaluate(x: 0)).must_equal false
      end

      it "should allow parenthesized boolean expressions in comparisons" do
        _(LiteralExpression.new(text: "x = (true or false)").evaluate(x: true)).must_equal true
      end

      it "should work with variable operands" do
        _(LiteralExpression.new(text: "x and y").evaluate(x: true, y: false)).must_equal false
        _(LiteralExpression.new(text: "a or b").evaluate(a: false, b: true)).must_equal true
        _(LiteralExpression.new(text: "a > b or c").evaluate(a: 1, b: 2, c: true)).must_equal true
        _(LiteralExpression.new(text: "a > b and c < d").evaluate(a: 2, b: 1, c: 1, d: 2)).must_equal true
        _(LiteralExpression.new(text: "a = b and c = d").evaluate(a: 1, b: 1, c: 2, d: 3)).must_equal false
      end

      it "should work with multi-word variable operands" do
        _(LiteralExpression.new(text: "is member and order total > 10").evaluate("is member": true, "order total": 20)).must_equal true
      end

      it "should only match keywords as whole words" do
        _(LiteralExpression.new(text: "ifx then 1 else 2")).wont_be :valid?
        _(LiteralExpression.new(text: "everyone in xs satisfies true")).wont_be :valid?
        _(LiteralExpression.new(text: "(a) andy")).wont_be :valid?
        _(LiteralExpression.new(text: "if x then 1 else 2").evaluate(x: true)).must_equal 1
      end

      it "should end names at instance" do
        _(LiteralExpression.new(text: "a instance b")).wont_be :valid?
      end

      it "should still allow keywords inside built-in function names" do
        _(LiteralExpression.new(text: 'get or else(x, "default")').evaluate(x: nil)).must_equal "default"
        _(LiteralExpression.new(text: "get  or\telse(null, 3)").evaluate).must_equal 3
      end

      it "should collapse whitespace inside names" do
        _(LiteralExpression.new(text: "order   total").evaluate("order total": 5)).must_equal 5
      end
    end

    # DMN 1.2+ spec, Section 10.3.1.2: "Java-style comments can be used,
    # i.e. '//' to end of line and /* ... */."
    describe :comments do
      it "should ignore a comment to end of line" do
        _(LiteralExpression.new(text: "1 + 2 // three").evaluate).must_equal 3
        _(LiteralExpression.new(text: "1 +\n// note\n2").evaluate).must_equal 3
      end

      it "should ignore a block comment" do
        _(LiteralExpression.new(text: "/* lead */ 1 /* one */ + 2").evaluate).must_equal 3
        _(LiteralExpression.new(text: "{a: 1, /* first */\n b: 2}").evaluate).must_equal({ "a" => 1, "b" => 2 })
        _(LiteralExpression.new(text: "for x in [1, 2] /* each */ return x").evaluate).must_equal [1, 2]
      end

      it "should still divide" do
        _(LiteralExpression.new(text: "6/2").evaluate).must_equal 3
        _(LiteralExpression.new(text: "6 / /* by */ 2").evaluate).must_equal 3
      end

      it "should keep comment markers inside strings and backtick names" do
        _(LiteralExpression.new(text: '"a // b /* c */"').evaluate).must_equal "a // b /* c */"
        _(LiteralExpression.new(text: "`a // b`").evaluate("a // b": 3)).must_equal 3
      end

      it "should not allow a comment inside a multi-word name" do
        _(LiteralExpression.new(text: "order total // c").evaluate("order total": 1)).must_equal 1
        _(LiteralExpression.new(text: "order /* c */ total").valid?).must_equal false
      end

      it "should not parse an unterminated or comment-only expression" do
        _(LiteralExpression.new(text: "1 /* never closed").valid?).must_equal false
        _(LiteralExpression.new(text: "// nothing else").valid?).must_equal false
      end
    end

    describe :string_concatenation do
      it "should eval string concatenation" do
        _(LiteralExpression.new(text: '"Hello " + "World"').evaluate).must_equal "Hello World"
        _(LiteralExpression.new(text: '"Very" + "Long" + "Word"').evaluate).must_equal "VeryLongWord"
      end

      it "should return nil when concatenating a nil value" do
        _(LiteralExpression.new(text: '"Hello " + name').evaluate).must_be_nil
        _(LiteralExpression.new(text: '"Hello " + name').evaluate(name: nil)).must_be_nil
        _(LiteralExpression.new(text: 'greeting + " Eric"').evaluate).must_be_nil
      end
    end

    describe :free_variables do
      it "should return an array variables used in an expression" do
        _(LiteralExpression.new(text: "a + b").free_variables).must_equal %w[a b]
        _(LiteralExpression.new(text: "person.income * person.age").free_variables).must_equal %w[person.income person.age]
      end

      it "should return an empty array when text is nil" do
        _(LiteralExpression.new(text: nil).free_variables).must_equal []
        _(LiteralExpression.new(text: nil).called_functions).must_equal []
      end

      it "should not include names the expression defines itself" do
        _(LiteralExpression.new(text: "for i in xs return i * factor").free_variables).must_equal %w[xs factor]
        _(LiteralExpression.new(text: "for i in xs, j in 1..i return j + partial").free_variables).must_equal %w[xs]
        _(LiteralExpression.new(text: "some x in xs satisfies x > y").free_variables).must_equal %w[xs y]
        _(LiteralExpression.new(text: "{a: 1, b: a + c}").free_variables).must_equal %w[c]
        _(LiteralExpression.new(text: "xs[item > y]").free_variables).must_equal %w[xs y]
        _(LiteralExpression.new(text: "xs[a > 1]").free_variables).must_equal %w[xs a]
        _(LiteralExpression.new(text: "xs[sum(item) > 1]").called_functions).must_equal %w[sum]
        _(UnaryTests.new(text: "count(?) > x").free_variables).must_equal %w[x]
      end
    end

    describe :builtin_functions do
      describe :conversion do
        it "should eval string" do
          _(LiteralExpression.new(text: "string(123)").evaluate).must_equal "123"
          _(LiteralExpression.new(text: "string(null)").evaluate).must_be_nil
        end

        it "should eval number" do
          _(LiteralExpression.new(text: 'number("123")').evaluate).must_equal 123
          _(LiteralExpression.new(text: "number(null)").evaluate).must_be_nil
        end
      end

      describe :boolean do
        it "should eval is defined" do
          _(LiteralExpression.new(text: 'is defined("Hello world")').evaluate).must_equal true
          _(LiteralExpression.new(text: "is defined(null)").evaluate).must_equal false
        end

        it "should say a missing variable or property isn't defined, as Camunda does, in strict mode too" do
          variables = { order: { id: 7 }, note: nil }
          [false, true].each do |strict|
            FEEL.config.strict = strict
            { "order.id" => true, "order.total" => false, "customer" => false, "customer.name" => false, "note" => false }.each do |name, defined|
              _(FEEL.evaluate("is defined(#{name})", variables: variables)).must_equal defined, "#{name}, strict: #{strict}"
            end
          end
          _ { FEEL.evaluate("customer + 1") }.must_raise EvaluationError # strict mode still raises elsewhere
        ensure
          FEEL.config.strict = false
        end

        it "should eval get or else" do
          _(LiteralExpression.new(text: 'get or else("Hello world", "Goodbye world")').evaluate).must_equal "Hello world"
          _(LiteralExpression.new(text: 'get or else(null, "Goodbye world")').evaluate).must_equal "Goodbye world"
        end
      end

      describe :string do
        it "should eval substring" do
          _(LiteralExpression.new(text: 'substring("Hello world", 1, 4)').evaluate).must_equal "Hell"
          _(LiteralExpression.new(text: "substring(null, 1, 4)").evaluate).must_be_nil
          _(LiteralExpression.new(text: 'substring("Hello world", null, 4)').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'substring("Hello world", 1, null)').evaluate).must_be_nil
        end

        it "should eval substring before" do
          _(LiteralExpression.new(text: 'substring before("Hello world", "world")').evaluate).must_equal "Hello "
          _(LiteralExpression.new(text: 'substring before(null, "world")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'substring before("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval substring after" do
          _(LiteralExpression.new(text: 'substring after("Hello world", "Hello")').evaluate).must_equal " world"
          _(LiteralExpression.new(text: 'substring after(null, "Hello")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'substring after("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval string length" do
          _(LiteralExpression.new(text: 'string length("Hello world")').evaluate).must_equal 11
          _(LiteralExpression.new(text: "string length(null)").evaluate).must_be_nil
        end

        it "should eval upper case" do
          _(LiteralExpression.new(text: 'upper case("Hello world")').evaluate).must_equal "HELLO WORLD"
          _(LiteralExpression.new(text: "upper case(null)").evaluate).must_be_nil
        end

        it "should eval lower case" do
          _(LiteralExpression.new(text: 'lower case("Hello world")').evaluate).must_equal "hello world"
          _(LiteralExpression.new(text: "lower case(null)").evaluate).must_be_nil
        end

        it "should eval contains" do
          _(LiteralExpression.new(text: 'contains("Hello world", "ello")').evaluate).must_equal true
          _(LiteralExpression.new(text: 'contains(null, "ello")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'contains("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval starts with" do
          _(LiteralExpression.new(text: 'starts with("Hello world", "Hello")').evaluate).must_equal true
          _(LiteralExpression.new(text: 'starts with(null, "Hello")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'starts with("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval ends with" do
          _(LiteralExpression.new(text: 'ends with("Hello world", "world")').evaluate).must_equal true
          _(LiteralExpression.new(text: 'ends with(null, "world")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'ends with("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval matches" do
          _(LiteralExpression.new(text: 'matches("Hello world", ".*world")').evaluate).must_equal true
          _(LiteralExpression.new(text: 'matches(null, ".*world")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'matches("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval replace" do
          _(LiteralExpression.new(text: 'replace("Hello world", "world", "universe")').evaluate).must_equal "Hello universe"
          _(LiteralExpression.new(text: 'replace(null, "world", "universe")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'replace("Hello world", null, "universe")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'replace("Hello world", "world", null)').evaluate).must_be_nil
        end

        it "should eval split" do
          _(LiteralExpression.new(text: 'split("Hello world", " ")').evaluate).must_equal ["Hello", "world"]
          _(LiteralExpression.new(text: 'split(null, " ")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'split("Hello world", null)').evaluate).must_be_nil
        end

        it "should eval strip" do
          _(LiteralExpression.new(text: 'strip(" Hello world ")').evaluate).must_equal "Hello world"
          _(LiteralExpression.new(text: "strip(null)").evaluate).must_be_nil
        end

        it "should eval extract" do
          _(LiteralExpression.new(text: 'extract("Hello world", "[a-z]+")').evaluate).must_equal ["ello", "world"]
          _(LiteralExpression.new(text: 'extract(null, "(Hello) (world)")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'extract("Hello world", null)').evaluate).must_be_nil
        end
      end

      describe :numeric do
        it "should eval decimal" do
          _(LiteralExpression.new(text: "decimal(1.234, 2)").evaluate).must_equal 1.23
          _(LiteralExpression.new(text: "decimal(null, 2)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "decimal(1.234, nil)").evaluate).must_be_nil
        end

        it "should eval floor" do
          _(LiteralExpression.new(text: "floor(1.234)").evaluate).must_equal 1
          _(LiteralExpression.new(text: "floor(null)").evaluate).must_be_nil
        end

        it "should eval ceiling" do
          _(LiteralExpression.new(text: "ceiling(1.234)").evaluate).must_equal 2
          _(LiteralExpression.new(text: "ceiling(null)").evaluate).must_be_nil
        end

        it "should eval round up" do
          _(LiteralExpression.new(text: "round up(1.234)").evaluate).must_equal 2
          _(LiteralExpression.new(text: "round up(null)").evaluate).must_be_nil
        end

        it "should eval round down" do
          _(LiteralExpression.new(text: "round down(1.234)").evaluate).must_equal 1
          _(LiteralExpression.new(text: "round down(null)").evaluate).must_be_nil
        end

        it "should eval abs" do
          _(LiteralExpression.new(text: "abs(-1.234)").evaluate).must_equal 1.234
          _(LiteralExpression.new(text: "abs(null)").evaluate).must_be_nil
        end

        it "should eval modulo" do
          _(LiteralExpression.new(text: "modulo(5, 2)").evaluate).must_equal 1
          _(LiteralExpression.new(text: "modulo(null, 2)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "modulo(5, null)").evaluate).must_be_nil
        end

        it "should eval sqrt" do
          _(LiteralExpression.new(text: "sqrt(4)").evaluate).must_equal 2
          _(LiteralExpression.new(text: "sqrt(null)").evaluate).must_be_nil
        end

        it "should eval log" do
          _(LiteralExpression.new(text: "log(10)").evaluate).must_equal 2.302585092994046
          _(LiteralExpression.new(text: "log(null)").evaluate).must_be_nil
        end

        it "should eval exp" do
          _(LiteralExpression.new(text: "exp(2)").evaluate).must_equal 7.38905609893065
          _(LiteralExpression.new(text: "exp(null)").evaluate).must_be_nil
        end

        it "should eval odd" do
          _(LiteralExpression.new(text: "odd(1)").evaluate).must_equal true
          _(LiteralExpression.new(text: "odd(2)").evaluate).must_equal false
          _(LiteralExpression.new(text: "odd(null)").evaluate).must_be_nil
        end

        it "should eval even" do
          _(LiteralExpression.new(text: "even(1)").evaluate).must_equal false
          _(LiteralExpression.new(text: "even(2)").evaluate).must_equal true
          _(LiteralExpression.new(text: "even(null)").evaluate).must_be_nil
        end

        it "should eval random number" do
          _(LiteralExpression.new(text: "random number(10)").evaluate).must_be :<, 10
          _(LiteralExpression.new(text: "random number(null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "random number()").evaluate).must_be :<, 1
        end
      end

      describe :list do
        it "should eval list contains" do
          _(LiteralExpression.new(text: 'list contains(["Hello", "world"], "world")').evaluate).must_equal true
          _(LiteralExpression.new(text: 'list contains(null, "world")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'list contains(["Hello", "world"], null)').evaluate).must_equal false
        end

        it "should eval count" do
          _(LiteralExpression.new(text: 'count(["Hello", "world"])').evaluate).must_equal 2
          _(LiteralExpression.new(text: "count(null)").evaluate).must_be_nil
        end

        it "should eval min" do
          _(LiteralExpression.new(text: "min([1, 2, 3])").evaluate).must_equal 1
          _(LiteralExpression.new(text: "min(null)").evaluate).must_be_nil
        end

        it "should eval max" do
          _(LiteralExpression.new(text: "max([1, 2, 3])").evaluate).must_equal 3
          _(LiteralExpression.new(text: "max(null)").evaluate).must_be_nil
        end

        it "should eval sum" do
          _(LiteralExpression.new(text: "sum([1, 2, 3])").evaluate).must_equal 6
          _(LiteralExpression.new(text: "sum(null)").evaluate).must_be_nil
        end

        it "should eval product" do
          _(LiteralExpression.new(text: "product([1, 2, 3])").evaluate).must_equal 6
          _(LiteralExpression.new(text: "product(null)").evaluate).must_be_nil
        end

        it "should eval mean" do
          _(LiteralExpression.new(text: "mean([1, 2, 3])").evaluate).must_equal 2
          _(LiteralExpression.new(text: "mean(null)").evaluate).must_be_nil
        end

        it "should eval median" do
          _(LiteralExpression.new(text: "median([1, 2, 3])").evaluate).must_equal 2
          _(LiteralExpression.new(text: "median(null)").evaluate).must_be_nil
        end

        it "should eval stddev" do
          _(LiteralExpression.new(text: "stddev([1, 2, 3])").evaluate).must_equal 1
          _(LiteralExpression.new(text: "stddev(null)").evaluate).must_be_nil
        end

        it "should eval mode" do
          _(LiteralExpression.new(text: "mode([1, 2, 2, 3])").evaluate).must_equal [2]
          _(LiteralExpression.new(text: "mode(null)").evaluate).must_be_nil
        end

        it "should eval all" do
          _(LiteralExpression.new(text: "all([true, true, true])").evaluate).must_equal true
          _(LiteralExpression.new(text: "all([true, false, true])").evaluate).must_equal false
          _(LiteralExpression.new(text: "all(null)").evaluate).must_be_nil
        end

        it "should eval any" do
          _(LiteralExpression.new(text: "any([true, false, false])").evaluate).must_equal true
          _(LiteralExpression.new(text: "any([false, false, false])").evaluate).must_equal false
          _(LiteralExpression.new(text: "any(null)").evaluate).must_be_nil
        end

        it "should eval sublist" do
          _(LiteralExpression.new(text: "sublist([1, 2, 3], 1, 2)").evaluate).must_equal [1, 2]
          _(LiteralExpression.new(text: "sublist([1, 2, 3], 1, null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "sublist([1, 2, 3], null, 2)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "sublist(null, 1, 2)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "sublist(null, null, null)").evaluate).must_be_nil
        end

        it "should eval append" do
          _(LiteralExpression.new(text: "append([1, 2, 3], 4)").evaluate).must_equal [1, 2, 3, 4]
          _(LiteralExpression.new(text: "append([1, 2, 3], null)").evaluate).must_equal [1, 2, 3, nil]
          _(LiteralExpression.new(text: "append(null, 4)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "append(null, null)").evaluate).must_be_nil
        end

        it "should eval concatenate" do
          _(LiteralExpression.new(text: "concatenate([1, 2, 3], [4, 5, 6])").evaluate).must_equal [1, 2, 3, 4, 5, 6]
          _(LiteralExpression.new(text: "concatenate([1, 2, 3], null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "concatenate([1, 2, 3], 4)").evaluate).must_equal [1, 2, 3, 4]
          _(LiteralExpression.new(text: "concatenate(null, null)").evaluate).must_be_nil
        end

        it "should eval insert before" do
          _(LiteralExpression.new(text: "insert before([1, 2, 3], 2, 4)").evaluate).must_equal [1, 4, 2, 3]
          _(LiteralExpression.new(text: "insert before([1, 2, 3], null, 4)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "insert before([1, 2, 3], 2, null)").evaluate).must_equal [1, nil, 2, 3]
          _(LiteralExpression.new(text: "insert before(null, null, null)").evaluate).must_be_nil
        end

        it "should eval remove" do
          _(LiteralExpression.new(text: "remove([1, 2, 3], 2)").evaluate).must_equal [1, 3]
          _(LiteralExpression.new(text: "remove(null, 2)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "remove([1, 2, 3], null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "remove(null, null)").evaluate).must_be_nil
        end

        it "should eval reverse" do
          _(LiteralExpression.new(text: "reverse([1, 2, 3])").evaluate).must_equal [3, 2, 1]
          _(LiteralExpression.new(text: "reverse(null)").evaluate).must_be_nil
        end

        it "should eval index of" do
          _(LiteralExpression.new(text: "index of([1, 2, 3, 2], 2)").evaluate).must_equal [2, 4]
          _(LiteralExpression.new(text: "index of([1, 2, 3], null)").evaluate).must_equal []
          _(LiteralExpression.new(text: "index of(null, 2)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "index of(null, null)").evaluate).must_be_nil
        end

        it "should eval union" do
          _(LiteralExpression.new(text: "union([1, 2, 3], [4, 5, 6])").evaluate).must_equal [1, 2, 3, 4, 5, 6]
          _(LiteralExpression.new(text: "union(null, [4, 5, 6])").evaluate).must_be_nil
          _(LiteralExpression.new(text: "union([1, 2, 3], null)").evaluate).must_be_nil
          _(LiteralExpression.new(text: "union(null, null)").evaluate).must_be_nil
        end

        it "should eval distinct values" do
          _(LiteralExpression.new(text: "distinct values([1, 2, 2, 3])").evaluate).must_equal [1, 2, 3]
          _(LiteralExpression.new(text: "distinct values(null)").evaluate).must_be_nil
        end

        it "should eval duplicate values" do
          _(LiteralExpression.new(text: "duplicate values([1, 2, 2, 3])").evaluate).must_equal [2]
          _(LiteralExpression.new(text: "duplicate values(null)").evaluate).must_be_nil
        end

        it "should eval flatten" do
          _(LiteralExpression.new(text: "flatten([[1, 2], [3, 4]])").evaluate).must_equal [1, 2, 3, 4]
          _(LiteralExpression.new(text: "flatten([null, [3, 4]])").evaluate).must_equal [nil, 3, 4]
          _(LiteralExpression.new(text: "flatten(null)").evaluate).must_be_nil
        end

        it "should eval sort" do
          _(LiteralExpression.new(text: "sort([3, 2, 1])").evaluate).must_equal [1, 2, 3]
          _(LiteralExpression.new(text: "sort(null)").evaluate).must_be_nil
        end

        it "should eval string join" do
          _(LiteralExpression.new(text: 'string join(["Hello", "world"], " ")').evaluate).must_equal "Hello world"
          _(LiteralExpression.new(text: 'string join(["Hello", "world"], null)').evaluate).must_equal "Helloworld"
          _(LiteralExpression.new(text: 'string join(null, " ")').evaluate).must_be_nil
        end
      end

      describe :context do
        it "should eval get value" do
          _(LiteralExpression.new(text: 'get value({"foo": "bar"}, "foo")').evaluate).must_equal "bar"
          _(LiteralExpression.new(text: 'get value({"foo": "bar"}, null)').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'get value(null, "foo")').evaluate).must_be_nil
        end

        it "should eval context put" do
          _(LiteralExpression.new(text: 'context put({"foo": "baz"}, "foo", "bar")').evaluate).must_equal({ "foo" => "bar" })
          _(LiteralExpression.new(text: 'context put({}, "foo", "bar")').evaluate).must_equal({ "foo" => "bar" })
          _(LiteralExpression.new(text: 'context put({"foo": "baz"}, "foo", null)').evaluate).must_equal({ "foo" => nil })
          _(LiteralExpression.new(text: 'context put(null, "foo", "bar")').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'context put({"foo": "baz"}, null, "bar")').evaluate).must_be_nil
        end

        it "should eval context merge" do
          _(LiteralExpression.new(text: 'context merge({"foo": "bar"}, {"bar": "baz"})').evaluate).must_equal({ "foo" => "bar", "bar" => "baz" })
          _(LiteralExpression.new(text: 'context merge(null, {"bar": "baz"})').evaluate).must_be_nil
          _(LiteralExpression.new(text: 'context merge({"foo": "bar"}, null)').evaluate).must_be_nil
          _(LiteralExpression.new(text: "context merge(null, null)").evaluate).must_be_nil
        end

        it "should eval get entries" do
          _(LiteralExpression.new(text: 'get entries({"foo": "bar"})').evaluate).must_equal [{ "key" => "foo", "value" => "bar" }]
          _(LiteralExpression.new(text: "get entries(null)").evaluate).must_be_nil
        end
      end

      describe :temporal do
        # DMN 1.5 Table 82: now() returns the current date and time, which FEEL
        # represents as a DateTime (a Time is a FEEL time).
        it "should eval now as a date and time" do
          travel_to Time.utc(2024, 3, 15, 10, 20, 30) do
            now = LiteralExpression.new(text: "now()").evaluate
            _(now).must_be_kind_of DateAndTime
            _(now.to_datetime).must_equal DateTime.new(2024, 3, 15, 10, 20, 30)
          end
        end

        # In UTC, as without Time.zone now() is in the host's zone.
        it "should use now with durations, comparisons and properties" do
          Time.use_zone("UTC") do
            travel_to Time.utc(2024, 3, 15, 10, 20, 30) do
              _(LiteralExpression.new(text: 'now() + duration("PT8H")').evaluate).must_equal DateTime.new(2024, 3, 15, 18, 20, 30)
              _(LiteralExpression.new(text: 'now() > date and time("2024-03-15T00:00:00")').evaluate).must_equal true
              _(LiteralExpression.new(text: "now().year").evaluate).must_equal 2024
              _(LiteralExpression.new(text: "now().hour").evaluate).must_equal 10
            end
          end
        end

        it "should eval today" do
          _(LiteralExpression.new(text: "today()").evaluate).must_be_kind_of Date
        end

        it "should eval today in the app's zone, as now does" do
          Time.use_zone("Pacific/Auckland") do
            travel_to Time.utc(2024, 3, 15, 20, 0, 0) do
              _(LiteralExpression.new(text: "today()").evaluate).must_equal Date.new(2024, 3, 16)
            end
          end
        end

        it "should eval day of week" do
          _(LiteralExpression.new(text: 'day of week(date("1963-01-01"))').evaluate).must_equal "Tuesday"
          _(LiteralExpression.new(text: "day of week(null)").evaluate).must_be_nil
        end

        it "should eval day of year" do
          _(LiteralExpression.new(text: 'day of year(date("1963-01-01"))').evaluate).must_equal 1
          _(LiteralExpression.new(text: "day of year(null)").evaluate).must_be_nil
        end

        it "should eval week of year" do
          _(LiteralExpression.new(text: 'week of year(date("1963-01-01"))').evaluate).must_equal 1
          _(LiteralExpression.new(text: "week of year(null)").evaluate).must_be_nil
        end

        it "should eval month of year" do
          _(LiteralExpression.new(text: 'month of year(date("1963-01-01"))').evaluate).must_equal "January"
          _(LiteralExpression.new(text: "month of year(null)").evaluate).must_be_nil
        end
      end

      it "should eval a nested mathematic operation" do
        _(LiteralExpression.new(text: "-(1 + (3 * 5))").evaluate).must_equal(-16)
      end

      it "should handle null in arithmetic negation" do
        _(LiteralExpression.new(text: "-(null)").evaluate).must_be_nil
      end
    end

    describe :called_functions do
      it "should name each function called, once" do
        _(LiteralExpression.new(text: "sum([1]) + max(count([1]), sum([2]))").called_functions).must_equal %w[sum max count]
        _(LiteralExpression.new(text: "").called_functions).must_equal []
        _(LiteralExpression.new(text: %q{date("2026-01-01") + duration(d)}).called_functions).must_equal ["date", "duration"]

      end
    end

    describe :from_json do
      it "should read string keys as well as symbols" do
        _(LiteralExpression.from_json("id" => "x", "text" => "1 + 1").evaluate).must_equal 2
        _(UnaryTests.from_json("id" => "x", "text" => "> 1").test(2)).must_equal true
      end
    end

    it "should raise Invalid for text it can't parse" do
      _ { LiteralExpression.new(text: "1 +").evaluate }.must_raise LiteralExpression::Invalid
    end
  end
end
