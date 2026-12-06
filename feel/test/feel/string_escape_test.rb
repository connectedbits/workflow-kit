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

    it "should read the rest of the escapes" do
      _(evaluate('"a\\rb"')).must_equal "a\rb"
      _(evaluate(%q("it\\'s"))).must_equal "it's"
    end

    it "should read a code point beyond the basic plane, as a surrogate pair or as \\U" do
      _(evaluate('"\\uD83D\\uDE00"')).must_equal "😀"
      _(evaluate('"\\U01F600"')).must_equal "😀"
    end

    it "should read half a surrogate pair, or a code point past Unicode, as the replacement character" do
      _(evaluate('"\\uD83Dx"')).must_equal "�x"
      _(evaluate('"\\uDE00"')).must_equal "�"
      _(evaluate('"\\U110000"')).must_equal "�"
    end
  end
end
