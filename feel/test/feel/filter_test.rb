# frozen_string_literal: true

require "test_helper"

module FEEL
  # Filters and indexes, `e1[e2]` (DMN 1.5 section 10.3.2.5 and Table 68).
  describe "filters" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    describe "indexes" do
      it "should count from 1 at the start and from -1 at the end" do
        _(evaluate("[1, 2, 3][1]")).must_equal 1
        _(evaluate("[1, 2, 3][3]")).must_equal 3
        _(evaluate("[1, 2, 3][-1]")).must_equal 3
        _(evaluate("[1, 2, 3][-3]")).must_equal 1
      end

      it "should be null out of range, at 0, or for a fraction" do
        _(evaluate("[1, 2, 3][0]")).must_be_nil
        _(evaluate("[1, 2, 3][4]")).must_be_nil
        _(evaluate("[1, 2, 3][-4]")).must_be_nil
        _(evaluate("[1, 2, 3][1.5]")).must_be_nil
        _(evaluate("[][1]")).must_be_nil
      end

      it "should index a value that isn't a list as a list of one" do
        _(evaluate("100[1]")).must_equal 100
        _(evaluate("true[1]")).must_equal true
        _(evaluate("100[2]")).must_be_nil
        _(evaluate("null[1]")).must_be_nil
      end

      it "should index names, invocations and nested lists" do
        _(evaluate("l[2]", l: [1, 2, 3])).must_equal 2
        _(evaluate("a.b[1]", a: { b: [7, 8] })).must_equal 7
        _(evaluate("f(3)[2]", f: ->(n) { (1..n).to_a })).must_equal 2
        _(evaluate("[[1, 2], [3]][1][2]")).must_equal 2
        _(evaluate("l[i]", l: [1, 2, 3], i: -1)).must_equal 3
      end
    end

    describe "boolean filters" do
      it "should keep the items for which the filter is true" do
        _(evaluate("[1, 2, 3, 4][item > 2]")).must_equal [3, 4]
        _(evaluate("[1, 2, 3, 4][item > 5]")).must_equal []
        _(evaluate("[][item > 1]")).must_equal []
      end

      it "should see a context item's entries without item." do
        _(evaluate("[{x: 1, y: 2}, {x: 2, y: 3}][x = 1]")).must_equal [{ "x" => 1, "y" => 2 }]
        _(evaluate("[{x: 1, y: 2}, {x: null, y: 3}][x < 2]")).must_equal [{ "x" => 1, "y" => 2 }]
      end

      it "should prefer a context item's own item entry" do
        _(evaluate("[{item: 1}, {item: 5}][item > 2]")).must_equal [{ "item" => 5 }]
      end

      it "should prefer the item's entry to a variable named by a Symbol" do
        _(evaluate("l[a > 1]", l: [{ a: 1 }, { a: 2 }], a: 0)).must_equal [{ "a" => 2 }]
      end

      it "should let a name it binds hide a variable named by a Symbol" do
        _(evaluate("for x in [1, 2] return x", x: 9)).must_equal [1, 2]
        _(evaluate("(function(x) x + 1)(1)", x: 9)).must_equal 2
        _(evaluate("some x in [1] satisfies x = 1", x: 9)).must_equal true
      end

      it "should see the variables around it" do
        _(evaluate("l[item > n]", l: [1, 2, 3], n: 2)).must_equal [3]
      end

      it "should filter a value that isn't a list as a list of one" do
        _(evaluate("100[true]")).must_equal [100]
        _(evaluate("100[false]")).must_equal []
        _(evaluate('"foo"[item = "foo"]')).must_equal ["foo"]
      end
    end

    describe "chains" do
      it "should follow a filter with a path or another filter" do
        _(evaluate("[{x: 1, y: 2}, {x: 2, y: 3}][x > 0].y")).must_equal [2, 3]
        _(evaluate("[{x: 1, y: 2}, {x: 2, y: 3}][1].y")).must_equal 2
        _(evaluate("l[item > 1][1]", l: [1, 2, 3])).must_equal 2
      end

      it "should combine with arithmetic, iteration and functions" do
        _(evaluate("l[1] + 1", l: [1, 2, 3])).must_equal 2
        _(evaluate("for i in l[item > 1] return i * 2", l: [1, 2, 3])).must_equal [4, 6]
        _(evaluate("count(l[item > 1])", l: [1, 2, 3])).must_equal 2
      end
    end
  end
end
