# frozen_string_literal: true

require "test_helper"

module FEEL
  # Ranges as values (DMN 1.5 section 10.3.2.7 and Table 42).
  describe "ranges" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    it "should be values with properties" do
      range = evaluate("(1..10]")
      _(range).must_equal FEEL::Range.new(1, 10, false, true)
      _(evaluate("[1..10].start")).must_equal 1
      _(evaluate("[1..10).end included")).must_equal false
      _(evaluate("(< 10).start")).must_be_nil
      _(evaluate("(<= 10).end included")).must_equal true
    end

    it "should compare by endpoints, inclusion and form" do
      _(evaluate("[1..10] = [1..10]")).must_equal true
      _(evaluate("[1..2] = [1..3]")).must_equal false
      _(evaluate("(1..10] = ]1..10]")).must_equal true
      _(evaluate("[1..10) = [1..10[")).must_equal true
      _(evaluate("(< 10) = (< 10)")).must_equal true
      _(evaluate("(< 10) = (null..10)")).must_equal false
      _(evaluate("(=10) = [10..10]")).must_equal false
    end

    it "should test with in, alone or in lists" do
      _(evaluate("5 in [1..10]")).must_equal true
      _(evaluate("1 in [[2..4], [1..3]]")).must_equal true
      _(evaluate("5 in [[2..4], [1..3]]")).must_equal false
      _(evaluate('"b" in [["f".."h"], ["a".."c"]]')).must_equal true
      _(evaluate('"a" in [1..3]')).must_be_nil
    end

    it "should test with = and !=" do
      _(evaluate("10 in =10")).must_equal true
      _(evaluate("10 in (=10)")).must_equal true
      _(evaluate("10 in !=10")).must_equal false
      _(evaluate("10 in !=11")).must_equal true
      _(evaluate("[1, 2, 3] in =[1, 2, 3]")).must_equal true
      _(evaluate("[1, 2, 3] in !=[1, 2, 3, 4]")).must_equal true
      _(FEEL.test(5, "!=5")).must_equal false
      _(FEEL.test(5, "=5")).must_equal true
    end

    it "should take lists and contexts on either side of in" do
      _(evaluate("[1, 2, 3] in [[1, 2, 3, 4], [1, 2, 3]]")).must_equal true
      _(evaluate('{a: "foo"} in {a: "foo"}')).must_equal true
      _(evaluate('{a: "foo"} in ({a: "bar"}, {a: "foo"})')).must_equal true
      _(evaluate('{c: "baz"} in [{b: "bar"}, {a: "foo"}]')).must_equal false
    end

    it "should take Ruby ranges as variables" do
      _(evaluate("r = [1..10]", r: (1..10))).must_equal true
      _(evaluate("r = [1..10)", r: (1...10))).must_equal true
      _(evaluate("r = (<= 10)", r: (..10))).must_equal true
      _(evaluate("r = (>= 1)", r: (1..))).must_equal true
      _(evaluate("10 in r", r: (1...10))).must_equal false
    end

    it "should return numeric endpoints as Ruby numbers" do
      _(evaluate("[1..2.5]").end).must_be_instance_of Float
    end

    it "should give each of its properties" do
      _(evaluate("[1..5].start")).must_equal 1
      _(evaluate("[1..5].end")).must_equal 5
      _(evaluate("[1..5).start included")).must_equal true
      _(evaluate("(1..5].start included")).must_equal false
      _(evaluate("[1..5).end included")).must_equal false
      _(evaluate("[1..5].other")).must_be_nil
    end
  end
end
