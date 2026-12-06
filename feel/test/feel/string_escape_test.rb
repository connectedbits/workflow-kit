# frozen_string_literal: true

require "test_helper"

module FEEL
  # String escapes (DMN 1.5 grammar rule 64).
  describe "string escapes" do
    def evaluate(text)
      FEEL.evaluate(text)
    end

    it "should read code points" do
      _(evaluate('"A"')).must_equal "A"
      _(evaluate('"\U01F40E"')).must_equal "🐎"
      _(evaluate('string length("\U01F40Eab")')).must_equal 3
    end

    it "should read a UTF-16 surrogate pair as one character" do
      _(evaluate('"🐎"')).must_equal "🐎"
      _(evaluate('"😀"')).must_equal "😀"
    end

    it "should keep any other escape, for regular expressions" do
      _(evaluate('"\s\d"')).must_equal "\\s\\d"
      _(evaluate('"a\tb\n\"\\\\"')).must_equal "a\tb\n\"\\"
    end
  end
end
