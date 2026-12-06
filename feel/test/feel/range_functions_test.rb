# frozen_string_literal: true

require "test_helper"

module FEEL
  # The range functions, by the examples in DMN 1.5 Table 78.
  describe "range functions" do
    def self.examples(name, trues, falses)
      it "should evaluate #{name}" do
        trues.each { |text| _(FEEL.evaluate(text)).must_equal true, text }
        falses.each { |text| _(FEEL.evaluate(text)).must_equal false, text }
      end
    end

    examples "before",
             ["before(1, 10)", "before(1, (1..10])", "before([1..10), 10)", "before([1..10], [15..20])", "before([1..10), [10..20])", "before([1..10], (10..20])"],
             ["before(10, 1)", "before(1, [1..10])", "before([1..10], 10)", "before([1..10], [10..20])"]
    examples "after",
             ["after(10, 5)", "after(10, [1..10))", "after([11..20], 10)", "after((11..20], 11)", "after([11..20], [1..11))", "after((11..20], [1..11])"],
             ["after(5, 10)", "after(10, [1..10])", "after([11..20], 12)", "after([1..10], [11..20])"]
    examples "meets", ["meets([1..5], [5..10])"], ["meets([1..5), [5..10])", "meets([1..5], (5..10])", "meets([1..5], [6..10])"]
    examples "met by", ["met by([5..10], [1..5])"], ["met by([5..10], [1..5))", "met by((5..10], [1..5])", "met by([6..10], [1..5])"]
    examples "overlaps",
             ["overlaps([1..5], [3..8])", "overlaps([3..5], [1..8])", "overlaps([1..5], [5..8])", "overlaps([5..8], [1..5])"],
             ["overlaps([1..5], [6..8])", "overlaps([1..5], (5..8])", "overlaps([1..5), [5..8])", "overlaps((5..8], [1..5))"]
    examples "overlaps before",
             ["overlaps before([1..5], [3..8])", "overlaps before([1..5], [5..8])", "overlaps before([1..5), (1..5])"],
             ["overlaps before([1..5], [6..8])", "overlaps before([1..5), [1..5])", "overlaps before([1..5], [1..5])"]
    examples "overlaps after",
             ["overlaps after([3..8], [1..5])", "overlaps after([5..8], [1..5])", "overlaps after((1..5], [1..5))"],
             ["overlaps after([6..8], [1..5])", "overlaps after([1..5], [1..5))", "overlaps after([1..5], [1..5])"]
    examples "finishes",
             ["finishes(10, [1..10])", "finishes([5..10], [1..10])", "finishes([5..10), [1..10))", "finishes((1..10], [1..10])"],
             ["finishes(10, [1..10))", "finishes([5..10), [1..10])"]
    examples "finished by",
             ["finished by([1..10], 10)", "finished by([1..10], [5..10])", "finished by([1..10], (1..10])"],
             ["finished by([1..10), 10)", "finished by([1..10], [5..10))"]
    examples "includes",
             ["includes([1..10], 5)", "includes([1..10], 1)", "includes([1..10], [4..6])", "includes([1..10], (1..10))", "includes([1..10), [5..10))"],
             ["includes([1..10], 12)", "includes((1..10], 1)", "includes([1..10), 10)"]
    examples "during",
             ["during(5, [1..10])", "during(10, [1..10])", "during([4..6], [1..10])", "during((1..10), [1..10])", "during([5..10), [1..10))"],
             ["during(12, [1..10])", "during(1, (1..10])", "during(10, [1..10))"]
    examples "starts",
             ["starts(1, [1..10])", "starts([1..5], [1..10])", "starts((1..5], (1..10])", "starts([1..10), [1..10])"],
             ["starts(1, (1..10])", "starts(2, [1..10])", "starts((1..5], [1..10])", "starts([1..5], (1..10])"]
    examples "started by",
             ["started by([1..10], 1)", "started by([1..10], [1..5])", "started by([1..10], [1..10))", "started by((1..10), (1..10))"],
             ["started by((1..10], 1)", "started by([1..10], (1..5])", "started by((1..10], [1..5])"]
    examples "coincides", ["coincides(5, 5)", "coincides([1..5], [1..5])"], ["coincides(3, 4)", "coincides((1..5), [1..5])", "coincides([1..5], [2..6])"]

    it "should take named parameters" do
      _(FEEL.evaluate("before(point1: 1, point2: 10)")).must_equal true
      _(FEEL.evaluate("includes(range: [1..10], point: 5)")).must_equal true
      _(FEEL.evaluate("overlaps(range1: [1..5], range2: [3..8])")).must_equal true
    end

    it "should work on dates" do
      _(FEEL.evaluate('during(@"2021-02-14", [@"2021-02-01"..@"2021-02-28"])')).must_equal true
    end

    it "should be null when an endpoint can't be compared" do
      _(FEEL.evaluate("before(1, null)")).must_be_nil
      _(FEEL.evaluate('before(1, ["a".."z"])')).must_be_nil
    end
  end
end
