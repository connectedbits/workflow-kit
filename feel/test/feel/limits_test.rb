# frozen_string_literal: true

require "test_helper"

module FEEL
  # The parse cache, scopes read through rather than copied, and the bounds
  # on what one evaluation may do.
  describe "performance and limits" do
    after do
      FEEL.config.max_steps = 1_000_000
      FEEL.config.max_length = 100_000
      FEEL.config.max_size = 10_000_000
      FEEL.config.parse_cache_size = 1_000
      FEEL.config.clock = nil
      FEEL.config.regexp_timeout = 1.0
    end

    it "should take a number nearer zero than decimal128 holds as zero, at once" do
      started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
      _(FEEL.evaluate("count(for i in 1..200 return 1e-999999999 + i)")).must_equal 200
      _(FEEL.evaluate('number("1e-999999999") + 1')).must_equal 1
      _(FEEL.evaluate("x + 1", variables: { x: BigDecimal("1e-999999999") })).must_equal 1
      _(::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started).must_be :<, 1 # 17 s, adding a billion digits
      _(LiteralExpression.new(text: "1e-6176 * 10").evaluate_feel).must_equal BigDecimal("1e-6175")
      _(FEEL.evaluate("1e-6177")).must_equal 0
    end

    it "should stop a regular expression that takes too long to match" do
      skip "Regexp timeouts need Ruby 3.2" unless defined?(Regexp::TimeoutError)
      FEEL.config.regexp_timeout = 0.1
      hostile = 'matches("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!", "^(a*)*\\\\1$")'
      error = _ { FEEL.evaluate(hostile) }.must_raise EvaluationError
      _(error.message).must_equal "A regular expression took more than 0.1 seconds to match (FEEL.config.regexp_timeout)."
      # No literal the text lacks (as a "b" would be), which Ruby 3.2 to 3.4 refuse at once without matching.
      _ { FEEL.evaluate('replace("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!", "^(a+)+\\\\1$", "x")') }.must_raise EvaluationError
      _(FEEL.evaluate('matches("abc", "^a.c$")')).must_equal true
      _(FEEL.evaluate('matches("abc", "(")')).must_be_nil # a pattern that's wrong is still null
    end


    it "should read the time from the clock it's given" do
      FEEL.config.clock = -> { Time.utc(2030, 1, 2, 3, 4, 5) }
      _(FEEL.evaluate("today()")).must_equal Date.new(2030, 1, 2)
      _(FEEL.evaluate("string(now())")).must_equal "2030-01-02T03:04:05Z"
      FEEL.config.clock = nil
      _(FEEL.evaluate("today()").year).must_be :<, 2030 # the system clock again
    end

    describe "the parse cache" do
      it "should parse text once, for every expression and thread that evaluates it" do
        Parser.clear_cache
        text = "a + b * 2"
        _(FEEL.evaluate(text, variables: { a: 1, b: 2 })).must_equal 5
        tree = Parser.parse(text)
        _(Thread.new { Parser.parse(text) }.value).must_be_same_as tree
        _(LiteralExpression.new(text: text).tree).must_be_same_as tree
      end

      it "should keep a tree apart for each set of names read whole, and for unary tests" do
        _(FEEL.evaluate("order total + 1", variables: { "order total" => 1 })).must_equal 2
        _(FEEL.evaluate("order total + 1", variables: { order: { total: 5 } })).must_be_nil
        _(FEEL.test(3, "> 1")).must_equal true
        _(Parser.parse_test("> 1")).wont_be_same_as Parser.parse("> 1")
      end

      it "should keep a tree under the text it was parsed from, though the caller changes theirs" do
        Parser.clear_cache
        text = +"1 + 1"
        tree = Parser.parse(text)
        text << "0"
        _(Parser::CACHE.keys.map(&:last)).must_equal ["1 + 1"]
        Parser::CACHE.rehash
        _(Parser.parse("1 + 10")).wont_be_same_as tree
        _(Parser.parse("1 + 1")).must_be_same_as tree
      end

      it "should freeze a tree, so no evaluation can change what others share" do
        tree = Parser.parse('for x in [1, 2] return {a: x, b: "c"}')
        _(tree).must_be :frozen?
        _(tree.iterators).must_be :frozen?
        _(tree.iterators.first.first).must_be :frozen?
        _ { tree.instance_variable_set(:@return_expr, nil) }.must_raise FrozenError
        _(FEEL.evaluate('for x in [1, 2] return {a: x, b: "c"}')).must_equal [{ "a" => 1, "b" => "c" }, { "a" => 2, "b" => "c" }]
      end

      it "should give a failure again, with where it is" do
        2.times do
          error = _ { FEEL.evaluate("sum([1, 2)") }.must_raise SyntaxError
          _(error.column).must_equal 10
        end
      end

      it "should keep only the most recently used" do
        FEEL.config.parse_cache_size = 2
        Parser.clear_cache
        first = Parser.parse("1 + 1")
        Parser.parse("2 + 2")
        _(Parser.parse("1 + 1")).must_be_same_as first # used again, so kept
        Parser.parse("3 + 3")
        _(Parser.parse("1 + 1")).must_be_same_as first
        _(Parser::CACHE.size).must_equal 2

        FEEL.config.parse_cache_size = 0
        _(Parser.parse("1 + 1")).wont_be_same_as first
      end
    end

    describe "scopes" do
      it "should give a function made in a loop the names it was made with" do
        _(FEEL.evaluate("for x in 1..3 return (function() x)")&.map(&:call)).must_equal [1, 2, 3]
      end

      it "should give partial the results so far, each item its own" do
        _(FEEL.evaluate("for i in 1..4 return if i = 1 then 1 else partial[-1] * i")).must_equal [1, 2, 6, 24]
        _(FEEL.evaluate("for i in 1..3 return partial")).must_equal [[], [[]], [[], [[]]]]
      end

      it "should read a filter's item and its entries over the names around it" do
        variables = { item: "outer", x: 0, list: [{ x: 1 }, { x: 2 }] }
        _(FEEL.evaluate("list[x > 1].x", variables: variables)).must_equal [2]
        _(FEEL.evaluate("[1, 2][item > 1]", variables: variables)).must_equal [2]
      end
    end

    describe "limits" do
      it "should stop a loop that runs away" do
        error = _ { FEEL.evaluate("for x in 1..1000000000 return x") }.must_raise EvaluationError
        _(error.message).must_equal "The expression took more than 1000000 steps (FEEL.config.max_steps)."
        _ { FEEL.evaluate("for x in 1..2000, y in 1..1000 return y") }.must_raise EvaluationError
        _ { FEEL.evaluate("some x in 1..2000000 satisfies x < 0") }.must_raise EvaluationError
      end

      it "should let a large loop through, under the limit" do
        _(FEEL.evaluate("count(for x in 1..900000 return x)")).must_equal 900_000
      end

      it "should count per evaluation, and per thread" do
        FEEL.config.max_steps = 10
        _(FEEL.evaluate("count(for x in 1..10 return x)")).must_equal 10
        _(FEEL.evaluate("count(for x in 1..10 return x)")).must_equal 10
        _ { FEEL.evaluate("count(for x in 1..11 return x)") }.must_raise EvaluationError
        _ { FEEL.evaluate("count(list[item > 0])", variables: { list: (1..11).to_a }) }.must_raise EvaluationError
        _(FEEL.test(3, "< count(for x in 1..10 return x)")).must_equal true
        _ { FEEL.test(3, "< count(for x in 1..11 return x)") }.must_raise EvaluationError
        _(Thread.new { FEEL.evaluate("count(for x in 1..10 return x)") }.value).must_equal 10
      end

      it "should take nil for no limit" do
        FEEL.config.max_steps = nil
        _(FEEL.evaluate("count(for x in 1..1200000 return x)")).must_equal 1_200_000
      end

      it "should refuse text too long, or nested too deeply to parse" do
        error = _ { FEEL.evaluate("1" * 100_001) }.must_raise SyntaxError
        _(error.message).must_equal "The expression is 100001 characters long, longer than FEEL.config.max_length (100000)."
        error = _ { FEEL.evaluate("(" * 200 + "1" + ")" * 200) }.must_raise SyntaxError
        _(error.message).must_match(/nests too deeply to parse/)
        _(FEEL.evaluate((1..300).map { |i| "if x = #{i} then #{i} else " }.join + "0", variables: { x: 300 })).must_equal 300
      end

      it "should stop text or a list from growing past max_size" do
        doubling = ("b".."z").each_with_index.map { |name, index| ", #{name}: #{("a".."y").to_a[index]} + #{("a".."y").to_a[index]}" }.join
        error = _ { FEEL.evaluate("string length({a: \"xxxxxxxxxx\"#{doubling}}.z)") }.must_raise EvaluationError
        _(error.message).must_equal "The expression made a value of 10485760 characters, more than FEEL.config.max_size (10000000)."

        FEEL.config.max_size = 5
        _(FEEL.evaluate('"ab" + "cde"')).must_equal "abcde"
        _ { FEEL.evaluate('"ab" + "cdef"') }.must_raise EvaluationError
        _ { FEEL.evaluate('string join(["ab", "cdef"])') }.must_raise EvaluationError
        _ { FEEL.evaluate("concatenate([1, 2, 3], [4, 5, 6])") }.must_raise EvaluationError
        _ { FEEL.evaluate("f()", variables: { f: -> { "too long" } }) }.must_raise EvaluationError
        FEEL.config.max_size = nil
        _(FEEL.evaluate('"ab" + "cdef"')).must_equal "abcdef"
      end

      it "should make recursion too deep an error FEEL raises" do
        deep = ->(n) { n.zero? ? 0 : deep.(n - 1) }
        error = _ { FEEL.evaluate("f()", variables: { f: -> { deep.(10_000_000) } }) }.must_raise EvaluationError
        _(error.message).must_equal "The expression nests or recurses too deeply to evaluate."
      end

      it "should let a function in a context call itself by name, to a limit" do
        fact = "fact: function(n) if n <= 1 then 1 else n * fact(n - 1)"
        _(FEEL.evaluate("{#{fact}, r: fact(5)}.r")).must_equal 120
        _(FEEL.evaluate("{#{fact}}.fact(6)")).must_equal 720
        error = _ { FEEL.evaluate("{f: function(n) if n = 0 then 0 else f(n - 1), r: f(1000000)}.r") }.must_raise EvaluationError
        _(error.message).must_equal "The expression nests or recurses too deeply to evaluate."
      end
    end
  end
end
