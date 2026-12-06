# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.3 String functions
    define("substring", :string, :number, [:opt, :number]) do |string, start, length = nil|
      chars = slice(string.chars, start, length)
      chars&.join
    end
    define("string length", :string, &:length)
    define("upper case", :string, &:upcase)
    define("lower case", :string, &:downcase)
    define("substring before", :string, :string) do |string, match|
      position = string.index(match)
      position ? string[0, position] : ""
    end
    define("substring after", :string, :string) do |string, match|
      position = string.index(match)
      position ? string[(position + match.length)..] : ""
    end
    define("replace", :string, :string, :string, [:opt, :string_or_null]) do |input, pattern, text, flags = nil|
      expression = regexp(pattern, flags)
      next nil if expression.match?("")

      input.gsub(expression) { replacement(text, Regexp.last_match) }
    end
    define("contains", :string, :string) { |string, match| string.include?(match) }
    define("starts with", :string, :string) { |string, match| string.start_with?(match) }
    define("ends with", :string, :string) { |string, match| string.end_with?(match) }
    define("matches", :string, :string, [:opt, :string_or_null]) do |input, pattern, flags = nil|
      regexp(pattern, flags).match?(input)
    end
    define("split", :string, :string) do |string, delimiter|
      expression = regexp(delimiter, nil)
      next nil if expression.match?("")

      string.split(expression, -1)
    end
    define("string join", :list, [:opt, :string_or_null]) do |list, delimiter = nil|
      next nil unless list.all? { |item| item.nil? || item.is_a?(String) }

      list.compact.join(delimiter.to_s)
    end
    # Not in the spec: every match of the pattern.
    define("extract", :string, :string) do |string, pattern|
      string.to_enum(:scan, regexp(pattern, nil)).map { Regexp.last_match[0] }
    end
    define("strip", :string, &:strip)
  end
end
