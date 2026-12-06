# frozen_string_literal: true

require "test_helper"

module FEEL
  # FEEL numbers are decimals, "equivalent to Java BigDecimal with
  # MathContext DECIMAL 128" (DMN 1.5): 34 significant digits, rounded half
  # even. Results come out as an Integer when whole, otherwise a Float.
  describe Number do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    describe "division" do
      it "should not truncate dividing integers" do
        _(evaluate("7 / 2")).must_equal 3.5
        _(evaluate("1 / 4")).must_equal 0.25
        _(evaluate("6 / 3")).must_equal 2
        _(evaluate("6 / 3")).must_be_kind_of Integer
      end

      it "should divide to 34 significant digits" do
        _(evaluate("string(1 / 3)")).must_equal "0.#{"3" * 34}"
        _(evaluate("string(2 / 3)")).must_equal "0.#{"6" * 33}7"
      end

      it "should be null when dividing by zero" do
        _(evaluate("1 / 0")).must_be_nil
        _(evaluate("1.5 / 0.0")).must_be_nil
      end
    end

    describe "decimals" do
      it "should add decimals exactly" do
        _(evaluate("0.1 + 0.2 = 0.3")).must_equal true
        _(evaluate("0.1 + 0.2")).must_equal 0.3
        _(evaluate("1.1 * 3 = 3.3")).must_equal true
      end

      it "should add Float variables as the decimals they print as" do
        _(evaluate("a + b = 0.3", a: 0.1, b: 0.2)).must_equal true
      end

      it "should round to 34 significant digits, half even" do
        _(evaluate("1234567890123456789012345678901234.5")).must_equal 1_234_567_890_123_456_789_012_345_678_901_234
        _(evaluate("1234567890123456789012345678901235.5")).must_equal 1_234_567_890_123_456_789_012_345_678_901_236
        _(evaluate("123456789012345678901234567890123456789")).must_equal 123_456_789_012_345_678_901_234_567_890_123_500_000
      end
    end

    describe "exponentiation" do
      it "should return decimals for negative exponents" do
        _(evaluate("2 ** -1")).must_equal 0.5
        _(evaluate("2 ** -1")).must_be_kind_of Float
        _(evaluate("10 ** -2")).must_equal 0.01
      end

      it "should take fractional exponents" do
        _(evaluate("4 ** 0.5")).must_equal 2
        _(evaluate("2 ** 0.5")).must_be_close_to 1.4142135623730951
      end

      it "should be null without a decimal value" do
        _(evaluate("(-8) ** 0.5")).must_be_nil
        _(evaluate("0 ** -1")).must_be_nil
      end

      it "should keep exact integers up to 34 digits" do
        _(evaluate("2 ** 100")).must_equal 2**100
      end

      it "should be null beyond decimal128's range, without computing the digits" do
        _(evaluate("10 ** 6144")).must_equal 10**6144
        _(evaluate("10 ** 6145")).must_be_nil
        _(evaluate("10 ** 999999999")).must_be_nil
        _(evaluate("1.0000001 ** 999999999")).must_be_within_epsilon 2.6881034324545805650e43, 1e-15
      end
    end

    describe "literals" do
      it "should read a number without its integer part" do
        _(evaluate(".872")).must_equal 0.872
        _(evaluate("-.872")).must_equal(-0.872)
      end

      it "should read scientific notation" do
        _(evaluate("1.2e3")).must_equal 1200
        _(evaluate("1E-2")).must_equal 0.01
        _(evaluate("-2.5E+2")).must_equal(-250)
        _(evaluate(".5e1")).must_equal 5
      end

      it "should read a whole decimal as an Integer" do
        _(evaluate("1.0")).must_equal 1
        _(evaluate("1.0")).must_be_kind_of Integer
      end
    end

    describe "negation" do
      it "should negate names, paths and invocations" do
        _(evaluate("-y", y: 1)).must_equal(-1)
        _(evaluate("1 - -y", y: 1)).must_equal 2
        _(evaluate("2 * -y", y: 1)).must_equal(-2)
        _(evaluate("-loan.rate", loan: { rate: 0.5 })).must_equal(-0.5)
        _(evaluate("-abs(-3)")).must_equal(-3)
        _(evaluate("- - y", y: 1)).must_equal 1
      end
    end

    describe "results" do
      it "should convert decimals inside lists and contexts" do
        result = evaluate("[1 / 4, {a: 1 / 2}]")
        _(result).must_equal [0.25, { "a" => 0.5 }]
        _(result.first).must_be_kind_of Float
        _(result.last["a"]).must_be_kind_of Float
      end

      it "should never return a Rational, Complex or BigDecimal" do
        ["1 / 3", "2 ** -1", "(-8) ** 0.5", "0.1 * 3", "mean([1, 2])"].each do |text|
          _(evaluate(text)).wont_be_kind_of Rational
          _(evaluate(text)).wont_be_kind_of Complex
          _(evaluate(text)).wont_be_kind_of BigDecimal
        end
      end

      it "should test inputs against decimals" do
        _(FEEL.test(0.3, "0.1 + 0.2")).must_equal true
        _(FEEL.test(0.5, "< 0.6")).must_equal true
        _(FEEL.test(0.75, "[0.5..1]")).must_equal true
      end
    end

    describe "functions from Ruby" do
      before { @functions = FEEL.config.functions }
      after { FEEL.config.functions = @functions }

      it "should get Floats, not BigDecimals, as configured functions" do
        FEEL.configure { |config| config.functions = { "kind" => ->(x) { x.class.name } } }
        _(evaluate("kind(1.5)")).must_equal "Float"
        _(evaluate("kind(3 / 2)")).must_equal "Float"
        _(evaluate("kind(2)")).must_equal "Integer"
      end

      it "should get Floats, not BigDecimals, as variables" do
        _(evaluate("kind(0.5)", kind: ->(x) { x.class.name })).must_equal "Float"
      end
    end

    describe "built-in functions" do
      it "should write numbers as plain decimals in string()" do
        _(evaluate("string(0.1 + 0.2)")).must_equal "0.3"
        _(evaluate("string(-0.5)")).must_equal "-0.5"
        _(evaluate("string(1.0)")).must_equal "1"
        _(evaluate("string(100)")).must_equal "100"
      end

      it "should not truncate mean()" do
        _(evaluate("mean([1, 2])")).must_equal 1.5
      end
    end
  end
end
