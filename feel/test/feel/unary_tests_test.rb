# frozen_string_literal: true

require "test_helper"

module FEEL
  describe UnaryTests do
    describe :valid? do
      it "should return true for valid tests" do
        _(UnaryTests.new(text: "< 4").valid?).must_equal true
        _(UnaryTests.new(text: "2,3,4").valid?).must_equal true
        _(UnaryTests.new(text: "[2..4]").valid?).must_equal true
      end

      it "should return true for nil and dash" do
        _(UnaryTests.new(text: nil).valid?).must_equal true
        _(UnaryTests.new(text: "-").valid?).must_equal true
      end

      it "should return false for syntax errors" do
        _(UnaryTests.new(text: 'HH:mm"').valid?).must_equal false
        _(UnaryTests.new(text: "[2..").valid?).must_equal false
      end
    end

    it "should always pass with '-'" do
      _(UnaryTests.new(text: "-").test(3)).must_equal true
      _(UnaryTests.new(text: "-").test(2)).must_equal true
    end

    it "should always pass with nil" do
      _(UnaryTests.new(text: nil).test(3)).must_equal true
      _(UnaryTests.new(text: nil).test(2)).must_equal true
    end

    describe :comparison do
      it "should default to equality" do
        _(UnaryTests.new(text: "3").test(3)).must_equal true
        _(UnaryTests.new(text: "3").test(2)).must_equal false
      end

      it "should test unary operators" do
        _(UnaryTests.new(text: "< 4").test(3)).must_equal true
        _(UnaryTests.new(text: "< 2").test(2)).must_equal false
        _(UnaryTests.new(text: "<= 3").test(3)).must_equal true
        _(UnaryTests.new(text: "<= 1").test(2)).must_equal false
      end
    end

    describe :interval do
      it "should support open intervals" do
        _(UnaryTests.new(text: "(2..4)").test(3)).must_equal true
        _(UnaryTests.new(text: "(2..4)").test(5)).must_equal false
        _(UnaryTests.new(text: "(2..4)").test(2)).must_equal false
        _(UnaryTests.new(text: "(2..4)").test(4)).must_equal false
      end

      it "should support closed intervals" do
        _(UnaryTests.new(text: "[2..4]").test(3)).must_equal true
        _(UnaryTests.new(text: "[2..4]").test(2)).must_equal true
        _(UnaryTests.new(text: "[2..4]").test(1)).must_equal false
      end

      it "should support reversed-bracket open intervals" do
        _(UnaryTests.new(text: "]2..4[").test(3)).must_equal true
        _(UnaryTests.new(text: "]2..4[").test(4)).must_equal false
      end

      it "should reject malformed brackets" do
        _(UnaryTests.new(text: "(1..10(").valid?).must_equal false
        _(UnaryTests.new(text: ")1..10)").valid?).must_equal false
      end
    end

    describe :disjunction do
      it "should test disjunction" do
        _(UnaryTests.new(text: "2,3,4").test(3)).must_equal true
        _(UnaryTests.new(text: "< 10, > 50").test(3)).must_equal true
      end
    end

    describe :expression do
      it "should match list literals by membership" do
        _(UnaryTests.new(text: "[1, 2]").test(2)).must_equal true
        _(UnaryTests.new(text: "[1, 2]").test(5)).must_equal false
      end

      it "should compare other values with the input" do
        _(UnaryTests.new(text: "{a: 1}").test(5)).must_equal false
        _(UnaryTests.new(text: "{a: 1}").test({ "a" => 1 })).must_equal true
      end

      it "should use a boolean result as the test" do
        _(UnaryTests.new(text: "x > 5 and x < 10").test(nil, x: 7)).must_equal true
        _(UnaryTests.new(text: "x > 5 and x < 10").test(nil, x: 1)).must_equal false
      end

      it "should use an instance of as the test" do
        _(UnaryTests.new(text: "x instance of number").test(5, x: 1)).must_equal true
        _(UnaryTests.new(text: "x instance of string").test(5, x: 1)).must_equal false
        _(UnaryTests.new(text: '"x" instance of string').test("x")).must_equal true
        _(UnaryTests.new(text: "? instance of number").test(5)).must_equal true
        _(UnaryTests.new(text: "? instance of number").test("5")).must_equal false
      end
    end

    describe :negation do
      it "should test negation" do
        _(UnaryTests.new(text: 'not("valid")').test("valid")).must_equal false
        _(UnaryTests.new(text: "not(2,3)").test(1)).must_equal true
      end

      it "should negate a bare not" do
        _(UnaryTests.new(text: "not 1").test(1)).must_equal false
        _(UnaryTests.new(text: "not 1").test(2)).must_equal true
      end

      it "should not split names that start with not" do
        _(UnaryTests.new(text: "notes").test(1, notes: 1)).must_equal true
        _(UnaryTests.new(text: "notes").test(2, notes: 1)).must_equal false
      end
    end

    describe :input_value_placeholder do
      it "should support ? in function invocations" do
        _(UnaryTests.new(text: 'contains(?, "Garbage cart")').test("Garbage cart pickup")).must_equal true
        _(UnaryTests.new(text: 'contains(?, "Garbage cart")').test("Recycling pickup")).must_equal false
      end

      it "should support ? in comparisons" do
        _(UnaryTests.new(text: "? > 10").test(15)).must_equal true
        _(UnaryTests.new(text: "? > 10").test(5)).must_equal false
        _(UnaryTests.new(text: "? = 5").test(5)).must_equal true
        _(UnaryTests.new(text: "? = 5").test(3)).must_equal false
        _(UnaryTests.new(text: "? > a and ? < b").test(5, a: 1, b: 10)).must_equal true
        _(UnaryTests.new(text: "? > a and ? < b").test(15, a: 1, b: 10)).must_equal false
        _(UnaryTests.new(text: "? in [1, 2]").test(1)).must_equal true
        _(UnaryTests.new(text: "? in [1, 2]").test(3)).must_equal false
        _(UnaryTests.new(text: "odd(?) and ? > 1").test(3, odd: ->(n) { n.odd? })).must_equal true
        _(UnaryTests.new(text: "odd(?) and ? > 1").test(1, odd: ->(n) { n.odd? })).must_equal false
        _(UnaryTests.new(text: 'contains(?, "a") or contains(?, "z")').test("zoo")).must_equal true
        _(UnaryTests.new(text: "? != 5").test(3)).must_equal true
      end

      it "should support ? in string functions" do
        _(UnaryTests.new(text: 'starts with(?, "Hello")').test("Hello World")).must_equal true
        _(UnaryTests.new(text: 'starts with(?, "Hello")').test("Goodbye")).must_equal false
        _(UnaryTests.new(text: 'ends with(?, "World")').test("Hello World")).must_equal true
      end

      it "should support ? in arithmetic expressions" do
        _(UnaryTests.new(text: "? + 5 > 10").test(6)).must_equal true
        _(UnaryTests.new(text: "? + 5 > 10").test(4)).must_equal false
      end

      it "should support ? in comma-separated tests" do
        _(UnaryTests.new(text: 'contains(?, "a"), contains(?, "b")').test("apple")).must_equal true
        _(UnaryTests.new(text: 'contains(?, "a"), contains(?, "b")').test("banana")).must_equal true
        _(UnaryTests.new(text: 'contains(?, "a"), contains(?, "b")').test("cherry")).must_equal false
      end

      it "should not treat ? inside a string literal as an input placeholder" do
        _(UnaryTests.new(text: 'string length("?")').test(1)).must_equal true
        _(UnaryTests.new(text: 'string length("?")').test(2)).must_equal false
      end

      it "should be valid" do
        _(UnaryTests.new(text: 'contains(?, "x")').valid?).must_equal true
        _(UnaryTests.new(text: "? > 10").valid?).must_equal true
        _(UnaryTests.new(text: "? + 5 > 10").valid?).must_equal true
      end
    end

    describe :comments do
      it "should ignore comments in unary tests" do
        _(UnaryTests.new(text: "> 3 // more than three").test(5)).must_equal true
        _(UnaryTests.new(text: "1, 2 /* or two */").test(2)).must_equal true
        _(UnaryTests.new(text: "/* anything */ -").test(5)).must_equal true
        _(UnaryTests.new(text: "? > 3 // full expression").test(5)).must_equal true
      end
    end

    describe :null_handling do
      it "should not match null input in comparisons" do
        _(UnaryTests.new(text: "< 4").test(nil)).must_equal false
        _(UnaryTests.new(text: "<= 4").test(nil)).must_equal false
        _(UnaryTests.new(text: "> 4").test(nil)).must_equal false
        _(UnaryTests.new(text: ">= 4").test(nil)).must_equal false
      end

      it "should not match null endpoint in comparisons" do
        _(UnaryTests.new(text: "< null").test(3)).must_equal false
      end

      it "should not match null in intervals" do
        _(UnaryTests.new(text: "[null..4]").test(3)).must_equal false
        _(UnaryTests.new(text: "[2..null]").test(3)).must_equal false
      end

      it "should not match null input in intervals" do
        _(UnaryTests.new(text: "[2..4]").test(nil)).must_equal false
      end
    end
  end
end
