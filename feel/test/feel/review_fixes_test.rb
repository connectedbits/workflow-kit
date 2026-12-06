# frozen_string_literal: true

require "test_helper"

module FEEL
  # Fixes from the consolidation review.
  describe "review fixes" do
    def evaluate(text, variables = {})
      FEEL.evaluate(text, variables: variables)
    end

    describe "named arguments to built-ins" do
      it "should bind them for built-ins outside the spec's tables by their own names" do
        _(evaluate("get or else(value: null, default: 1)")).must_equal 1
        _(evaluate('extract(string: "a1b22", pattern: "\\d+")')).must_equal %w[1 22]
        _(evaluate("is defined(value: 1)")).must_equal true
      end

      it "should bind strip's" do
        _(evaluate('strip(string: " a ")')).must_equal "a"
      end

      it "should make a call no signature fits null" do
        _(evaluate("append(list: [1], item: 2)")).must_be_nil
      end

      it "should take scale as optional where the function does" do
        _(evaluate("round up(n: 5.5)")).must_equal 6
        _(evaluate("round down(n: 5.5)")).must_equal 5
      end
    end

    describe "conditions" do
      it "should take the else branch unless the condition is true" do
        _(evaluate('if 5 then "a" else "b"')).must_equal "b"
        _(evaluate('if null then "a" else "b"')).must_equal "b"
      end

      it "should match a unary test only when it is true" do
        _(FEEL.test(5, "? + 1")).must_equal false
        _(FEEL.test(5, "? > 1")).must_equal true
      end

      it "should not match a negated test that is null" do
        _(FEEL.test(nil, "not(< 3)")).must_equal false
        _(FEEL.test(5, "not(< 3)")).must_equal true
        _(FEEL.test(1, "not(< 3)")).must_equal false
      end
    end

    describe "numbers from Ruby" do
      it "should take NaN and infinity as null" do
        _(evaluate("x + 1", x: Float::NAN)).must_be_nil
        _(evaluate("[1, 2, 3][x]", x: Float::NAN)).must_equal [] # a null filter keeps nothing
        _(evaluate("x", x: Float::INFINITY)).must_be_nil
      end

      it "should take floats and rationals as decimals" do
        _(evaluate("distinct values([x, 0.1])", x: 0.1)).must_equal [0.1]
        _(evaluate("string(x)", x: 1/3r)).must_equal "0.3333333333333333333333333333333333"
      end
    end

    describe "string()" do
      it "should write lists and contexts as FEEL" do
        _(evaluate("string([1.5, 2])")).must_equal "[1.5, 2]"
        _(evaluate('string({a: 1.5, b: "x", c: [null, true]})')).must_equal '{a: 1.5, b: "x", c: [null, true]}'
      end
    end
  end
end

module FEEL
  describe "configured functions" do
    after { FEEL.config.functions = {} }

    it "should leave the caller's variables unchanged" do
      variables = { c: { a: 1, l: [{ b: 2 }] } }
      before = Marshal.load(Marshal.dump(variables))
      FEEL.evaluate('context put(c, "z", 9)', variables: variables)
      FEEL.evaluate("for x in c.l return x.b", variables: variables)
      _(variables).must_equal before
    end

    it "should give them a Ruby hash as a context, named by Strings at every level" do
      FEEL.config.functions = { "get" => ->(context, key) { context[key] } }
      _(FEEL.evaluate('get(c, "a")', variables: { c: { a: 1 } })).must_equal 1
      _(FEEL.evaluate('get(c.b, "d")', variables: { c: { b: { d: 2 } } })).must_equal 2
      _(FEEL.evaluate("c", variables: { c: { a: [{ b: 1 }] } })).must_equal({ "a" => [{ "b" => 1 }] })
    end

    it "should see a change to them, even one made in place" do
      FEEL.config.functions = { "twice" => ->(x) { x * 2 } }
      _(FEEL.evaluate("twice(2)")).must_equal 4
      FEEL.config.functions["thrice"] = ->(x) { x * 3 }
      _(FEEL.evaluate("thrice(2)")).must_equal 6
      FEEL.config.functions = nil
      _(FEEL.evaluate("twice(2)")).must_be_nil
    end
  end
end
