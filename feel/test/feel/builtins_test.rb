# frozen_string_literal: true

require "test_helper"

module FEEL
  # The built-in functions, by the examples in DMN 1.5 section 10.3.4.
  describe Builtins do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    describe "parameter domains" do
      it "should be null for an argument outside a parameter's domain" do
        _(evaluate("upper case(5)")).must_be_nil
        _(evaluate("not(5)")).must_be_nil
        _(evaluate("abs(null)")).must_be_nil
        _(evaluate("odd(2.5)")).must_be_nil
      end

      it "should be null for the wrong number of arguments" do
        _(evaluate('upper case("a", "b")')).must_be_nil
        _(evaluate("abs()")).must_be_nil
      end

      it "should take a value that isn't a list as a list of one" do
        _(evaluate("count(5)")).must_equal 1
        _(evaluate("concatenate([1], 2)")).must_equal [1, 2]
      end

      it "should take a list of one as its item where a single value is expected" do
        _(evaluate('contains(["foobar"], "of")')).must_equal false
        _(evaluate('upper case(["bob"])')).must_equal "BOB"
        _(evaluate('upper case(["a", "b"])')).must_be_nil
      end

      it "should truncate positions, lengths and scales" do
        _(evaluate('substring("foobar", 3, 3.8)')).must_equal "oba"
        _(evaluate("decimal(1/3, 2.5)")).must_equal 0.33
      end
    end

    describe "conversion functions" do
      it "should read numbers with separators" do
        _(evaluate('number("1 000,0", " ", ",")')).must_equal 1000
        _(evaluate('number("1,000.5", ",", ".")')).must_equal 1000.5
        _(evaluate('number("12")')).must_equal 12
        _(evaluate('number("1.000,0", ".", ".")')).must_be_nil
        _(evaluate('number("abc")')).must_be_nil
      end

      it "should read ranges" do
        _(evaluate('range("[18..21)")')).must_equal FEEL::Range.new(18, 21, true, false)
        _(evaluate('range("[2..)") = (>= 2)')).must_equal true
        _(evaluate('range("(..2)") = (< 2)')).must_equal true
        _(evaluate('range("[..2]")')).must_be_nil
        _(evaluate('range("")')).must_be_nil
        _(evaluate('range("[a..b]")')).must_be_nil
      end
    end

    describe "string functions" do
      it "should take substrings by position, from either end" do
        _(evaluate('substring("foobar", 3)')).must_equal "obar"
        _(evaluate('substring("foobar", -2, 1)')).must_equal "a"
        _(evaluate('substring("\U01F40Eab", 2)')).must_equal "ab"
        _(evaluate('substring("foobar", 0)')).must_be_nil
        _(evaluate('substring before("foobar", "xyz")')).must_equal ""
        _(evaluate('substring after("foobar", "ob")')).must_equal "ar"
      end

      it "should replace and match with XPath regular expressions" do
        _(evaluate('replace("abcd", "(ab)|(a)", "[1=$1][2=$2]")')).must_equal "[1=ab][2=]cd"
        _(evaluate('replace("abc", "B", "x", "i")')).must_equal "axc"
        _(evaluate('replace("abc", "", "x")')).must_be_nil
        _(evaluate('matches("foobar", "^fo*b")')).must_equal true
        _(evaluate('matches("a\nb", "^b")')).must_equal false
        _(evaluate('matches("a\nb", "^b", "m")')).must_equal true
        _(evaluate('matches("Mary\u000DJones", "Mary.Jones")')).must_equal false
        _(evaluate('matches("O", "[A-Z-[OI]]")')).must_equal false
        _(evaluate('matches("hello world", "hello\ sworld", "x")')).must_equal true
        _(evaluate('matches("abc", "(a)[\1]")')).must_be_nil
        _(evaluate('matches("abc", "[")')).must_be_nil
      end

      it "should split and join" do
        _(evaluate('split("John Doe", "\s")')).must_equal %w[John Doe]
        _(evaluate('split("a;b;c;;", ";")')).must_equal ["a", "b", "c", "", ""]
        _(evaluate('string join(["a", null, "c"], "X")')).must_equal "aXc"
        _(evaluate('string join(["a", "b"])')).must_equal "ab"
        _(evaluate('string join(["a", 1])')).must_be_nil
      end
    end

    describe "list functions" do
      it "should take a list or several arguments" do
        _(evaluate("max(1, 2, 3)")).must_equal 3
        _(evaluate("min([1, 2, 3])")).must_equal 1
        _(evaluate("sum(1, 2, 3)")).must_equal 6
        _(evaluate("sum([])")).must_be_nil
        _(evaluate("mean(1, 2, 3)")).must_equal 2
        _(evaluate("product(2, 3, 4)")).must_equal 24
        _(evaluate("max([])")).must_be_nil
        _(evaluate('max(1, "a")')).must_be_nil
      end

      it "should combine booleans three-valued" do
        _(evaluate("all([false, null, true])")).must_equal false
        _(evaluate("all([])")).must_equal true
        _(evaluate("all(0)")).must_be_nil
        _(evaluate("any([false, null, true])")).must_equal true
        _(evaluate("any([])")).must_equal false
      end

      it "should compute statistics" do
        _(evaluate("median(8, 2, 5, 3, 4)")).must_equal 4
        _(evaluate("median([6, 1, 2, 3])")).must_equal 2.5
        _(evaluate("stddev(2, 4, 7, 5)")).must_be_within_epsilon 2.0816659994661327, 1e-15
        _(evaluate("stddev([47])")).must_be_nil
        _(evaluate("mode([6, 1, 9, 6, 1])")).must_equal [1, 6]
        _(evaluate("mode([])")).must_equal []
      end

      it "should leave the list unchanged" do
        list = [1, 2, 3]
        _(evaluate("insert before(l, 1, 0)", l: list)).must_equal [0, 1, 2, 3]
        _(evaluate("remove(l, -1)", l: list)).must_equal [1, 2]
        _(evaluate("list replace(l, 2, 9)", l: list)).must_equal [1, 9, 3]
        _(list).must_equal [1, 2, 3]
      end

      it "should replace by a match function" do
        _(evaluate("list replace([2, 4, 7, 8], function(item, newItem) item < newItem, 5)")).must_equal [5, 5, 7, 8]
        _(evaluate("list replace([2, 4], function(item, newItem) item, 5)")).must_be_nil
      end

      it "should find every position" do
        _(evaluate("index of([1, 2, 3, 2], 2)")).must_equal [2, 4]
        _(evaluate("sublist([4, 5, 6], 1, 2)")).must_equal [4, 5]
        _(evaluate("sublist([4, 5, 6], 2, 5)")).must_be_nil
        _(evaluate("union([1, 2], [2, 3])")).must_equal [1, 2, 3]
        _(evaluate("append([1], 2, 3)")).must_equal [1, 2, 3]
      end

      it "should sort, by a precedes function" do
        _(evaluate("sort([3, 1, 2])")).must_equal [1, 2, 3]
        _(evaluate("sort(list: [3, 1, 4, 5, 2], precedes: function(x, y) x < y)")).must_equal [1, 2, 3, 4, 5]
        _(evaluate("sort([3, 1, 2], function(x, y) x > y)")).must_equal [3, 2, 1]
        _(evaluate('sort([1, "a"])')).must_be_nil
      end
    end

    describe "numeric functions" do
      it "should round with each mode" do
        _(evaluate("decimal(1/3, 2)")).must_equal 0.33
        _(evaluate("decimal(2.5, 0)")).must_equal 2
        _(evaluate("floor(-1.56, 1)")).must_equal(-1.6)
        _(evaluate("ceiling(-1.56, 1)")).must_equal(-1.5)
        _(evaluate("round up(-5.5, 0)")).must_equal(-6)
        _(evaluate("round down(-5.5, 0)")).must_equal(-5)
        _(evaluate("round half up(-1.126, 2)")).must_equal(-1.13)
        _(evaluate("round half down(5.5, 0)")).must_equal 5
      end

      it "should compute" do
        _(evaluate("modulo(-12, 5)")).must_equal 3
        _(evaluate("modulo(10.1, -4.5)")).must_equal(-3.4)
        _(evaluate("modulo(1, 0)")).must_be_nil
        _(evaluate("sqrt(16)")).must_equal 4
        _(evaluate("sqrt(-1)")).must_be_nil
        _(evaluate("log(10)")).must_be_within_epsilon 2.302585092994046, 1e-15
        _(evaluate("log(0)")).must_be_nil
        _(evaluate("exp(5)")).must_be_within_epsilon 148.4131591025766, 1e-15
        _(evaluate("abs(-10)")).must_equal 10
        _(evaluate("even(2)")).must_equal true
      end
    end

    describe "context functions" do
      it "should put, also at a path, leaving the context unchanged" do
        context = { "x" => 1 }
        _(evaluate('context put(c, "y", 2)', c: context)).must_equal({ "x" => 1, "y" => 2 })
        _(context).must_equal({ "x" => 1 })
        _(evaluate('context put({x: 1, y: {a: 0}}, ["y", "a"], 2)')).must_equal({ "x" => 1, "y" => { "a" => 2 } })
        _(evaluate("context put({x: 1}, [], 2)")).must_be_nil
      end

      it "should build, merge and list entries" do
        _(evaluate('context([{key: "a", value: 1}, {key: "b", value: 2, other: 3}])')).must_equal({ "a" => 1, "b" => 2 })
        _(evaluate('context([{key: "a", value: 1}, {key: "b"}])')).must_be_nil
        _(evaluate('context([{key: "a", value: 1}, {key: "a", value: 2}])')).must_be_nil
        _(evaluate("context merge([{x: 1, y: 0}, {y: 2}])")).must_equal({ "x" => 1, "y" => 2 })
        _(evaluate("get entries({a: 1})")).must_equal [{ "key" => "a", "value" => 1 }]
        _(evaluate('get value({a: 1}, "a")')).must_equal 1
        _(evaluate('get value(c, "a")', c: { a: 1 })).must_equal 1
      end
    end

    describe "temporal functions" do
      it "should name days and months" do
        _(evaluate('day of week(date("2019-09-17"))')).must_equal "Tuesday"
        _(evaluate('month of year(date("2019-09-17"))')).must_equal "September"
        _(evaluate('day of year(date("2019-09-17"))')).must_equal 260
        _(evaluate('week of year(date("2005-01-01"))')).must_equal 53
      end
    end

    describe "found untested by coverage" do
      it "should read an XML Schema block name in a pattern" do
        _(evaluate('matches("abc", "^\\p{IsBasicLatin}+$")')).must_equal true
        _(evaluate('matches("абв", "^\p{IsCyrillic}+$")')).must_equal true
        _(evaluate('matches("абв", "^\p{IsBasicLatin}+$")')).must_equal false
        _(evaluate('matches("abc", "^\\p{Is")')).must_be_nil
      end

      it "should read escapes in a replacement, and refuse any other" do
        _(evaluate('replace("abc", "b", "\\$")')).must_equal "a$c"
        _(evaluate('replace("abc", "b", "\\\\\\\\")')).must_equal "a\\c"
        _(evaluate('replace("abc", "b", "\\\\x")')).must_be_nil
        _(evaluate('replace("abc", "b", "$")')).must_be_nil
      end

      it "should take a time of a time" do
        _(evaluate('time(time("10:00:00")) = time("10:00:00")')).must_equal true
      end

      it "should give a Ruby date as text" do
        _(evaluate("string(d)", d: Date.new(2030, 1, 2))).must_equal "2030-01-02"
      end

      it "should take the absolute value of a duration of either kind" do
        _(evaluate('abs(duration("-P1D")) = duration("P1D")')).must_equal true
        _(evaluate('abs(duration("-P1Y")) = duration("P1Y")')).must_equal true
        _(evaluate('abs(duration("P1D")) = duration("P1D")')).must_equal true
      end

      it "should give the day of the week of a date and time" do
        _(evaluate('day of week(date and time("2030-01-01T10:00:00"))')).must_equal "Tuesday"
      end

      it "should tell equal temporal values apart from others in distinct values" do
        list = 'date("2020-01-01"), date("2020-01-01"), duration("P1D"), duration("P1D"), time("10:00:00"), time("10:00:00"), ' \
               'date and time("2020-01-01T10:00:00"), date and time("2020-01-01T10:00:00"), duration("PT24H")'
        _(evaluate("count(distinct values([#{list}]))")).must_equal 4
      end

      it "should keep the order of items a precedes function calls equal" do
        _(evaluate("sort([{k: 1, v: 1}, {k: 0, v: 2}, {k: 1, v: 3}], function(a, b) a.k < b.k).v")).must_equal [2, 1, 3]
      end
    end
  end
end
