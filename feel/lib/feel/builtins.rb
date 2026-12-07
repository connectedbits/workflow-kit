# frozen_string_literal: true

require "bigdecimal/math"

module FEEL
  # The built-in functions (DMN 1.5 section 10.3.4), with their parameter
  # domains: "Whenever a parameter is outside its domain, the result of the
  # built-in is null." Values in and out are FEEL's own (see FEEL::Number).
  # Parameter names for named arguments are in Parameters::BUILTINS.
  module Builtins
    # A built-in function: overloads, each with parameter types and a body,
    # tried in order. The first whose parameters fit the arguments is
    # called; if none does, or the body raises, the result is null.
    class Builtin
      Overload = Struct.new(:types, :body)

      attr_reader :name

      def initialize(name)
        @name = name
        @overloads = []
      end

      # The body becomes a method of Builtins, which takes its arguments
      # strictly: a block called with one list would spread it over its
      # parameters.
      def overload(types, body)
        method_name = :"#{@name} #{@overloads.size}"
        Builtins.define_singleton_method(method_name, &body)
        @overloads << Overload.new(types, Builtins.method(method_name))
        self
      end

      def feel_builtin?
        true
      end

      # Parameter names for named arguments, for a built-in the spec's
      # tables don't list (see Parameters::BUILTINS): those of each overload
      # whose block names its parameters and takes a fixed number of them.
      def feel_signatures
        @overloads.filter_map do |overload|
          parameters = overload.body.parameters
          next if parameters.any? { |kind, name| name.nil? || kind == :rest }

          parameters.map { |kind, name| "#{name.to_s.tr('_', ' ')}#{'?' if kind == :opt}" }
        end
      end

      def call(*args)
        call_overloads(@overloads, args)
      end

      # A call whose named arguments bound to `signature` (parameter names):
      # only the overloads whose block has those names apply, when any does.
      def call_as(signature, *args)
        named = @overloads.select do |overload|
          overload.body.parameters.map { |_kind, name| name.to_s.tr("_", " ") } == signature
        end
        call_overloads(named.empty? ? @overloads : named, args)
      end

      private

      def call_overloads(overloads, args)
        overloads.each do |overload|
          converted = Builtins.bind(overload.types, args)
          next unless converted

          return overload.body.call(*converted)
        end
        nil
      # Math::DomainError is an ArgumentError, FloatDomainError a RangeError.
      rescue ArgumentError, TypeError, NoMethodError, ZeroDivisionError, RegexpError, RangeError, IndexError => e
        raise Builtins.regexp_timed_out if Builtins.timed_out?(e)

        nil
      end
    end

    module_function

    # The arguments converted to the parameter types, or nil if they don't
    # fit. A type is a Symbol, or [:opt, type] for an optional parameter, or
    # [:rest, type] for one or more more.
    def bind(types, args)
      converted = []
      index = 0
      types.each do |type|
        kind, type = type.is_a?(Array) ? type : [:req, type]
        case kind
        when :req
          return nil if index >= args.size
          value = convert(type, args[index])
          return nil if value == :invalid
          converted << value
          index += 1
        when :opt
          break if index >= args.size
          value = convert(type, args[index])
          return nil if value == :invalid
          converted << value
          index += 1
        when :rest
          return nil if index >= args.size
          rest = args[index..].map { |arg| convert(type, arg) }
          return nil if rest.include?(:invalid)
          converted.concat(rest)
          index = args.size
        end
      end
      index == args.size ? converted : nil
    end

    # Parameter types of a single value, which no list fits.
    SINGLE_TYPES = %i[number integer string string_or_null boolean context function range number_or_duration date].freeze

    # The value for a parameter of the type, or :invalid. A value that isn't
    # a list is a list of one where a list is expected, and a list of one is
    # its item where a single value is (DMN 1.5 section 10.3.2.9.4, "to
    # singleton list" and "from singleton list"). Null fits only `any`, and
    # the `*_or_null` types.
    def convert(type, value)
      value = value.first if value.is_a?(Array) && value.size == 1 && SINGLE_TYPES.include?(type)
      return :invalid unless type.to_s.end_with?("_or_null") || type == :any || !value.nil?

      fits = case type
      when :any, :not_null then true
      when :number then number?(value)
      when :integer then integer?(value)
      when :string, :string_or_null then value.nil? || value.is_a?(String)
      when :boolean then value == true || value == false
      when :context then value.is_a?(Hash)
      when :function then value.respond_to?(:call)
      when :list then return value.is_a?(Array) ? value : [value]
      when :range then value.is_a?(FEEL::Range)
      when :point then !value.is_a?(FEEL::Range)
      when :number_or_duration then number?(value) || value.is_a?(Duration)
      # A date, or the date of a date and time.
      when :date then return value.is_a?(DateAndTime) ? value.date : (value.is_a?(Date) ? value : :invalid)
      else raise ArgumentError, "unknown parameter type #{type}"
      end
      fits ? value : :invalid
    end

    def number?(value)
      Kind.of(value) == :number
    end

    def integer?(value)
      number?(value) && value == value.to_i
    end

    # A BigDecimal, for the math BigDecimal has and Integer lacks.
    def big(number)
      BigDecimal(Number.decimal(number))
    end

    def feel_type(value)
      Kind.of(value) || value.class
    end

    # For the range functions: comparisons that are null when the values
    # can't be compared, and three-valued and/or.
    def lt(left, right)
      AST::Comparison.compare("<", left, right)
    end

    def eq(left, right)
      return nil if left.nil? || right.nil?

      AST::Comparison.compare("=", left, right)
    end

    def all(*values)
      Logic.all(values)
    end

    def any(*values)
      Logic.any(values)
    end

    # Whether the point is in the range, or the inner range in the outer.
    def contains(range, point)
      any(all(lt(range.start, point), lt(point, range.end)),
          all(eq(range.start, point), range.start_included),
          all(eq(range.end, point), range.end_included))
    end

    def encloses(outer, inner)
      all(any(lt(outer.start, inner.start), all(eq(outer.start, inner.start), outer.start_included || !inner.start_included)),
          any(lt(inner.end, outer.end), all(eq(outer.end, inner.end), outer.end_included || !inner.end_included)))
    end

    def numbers?(list)
      list.all? { |item| number?(item) }
    end

    # The 0-based index for a 1-based position (truncated to an integer),
    # counting from the end when negative; nil when 0 or out of range.
    def index(position, size)
      position = position.to_i
      return nil if position.zero? || position.abs > size

      position.positive? ? position - 1 : size + position
    end

    # `substring` and `sublist`: `length` items from `start` (DMN 1.5
    # Tables 74 and 75), or nil when either is out of its domain.
    def slice(items, start, length)
      from = index(start, items.size)
      return nil unless from
      return items[from..] if length.nil?
      return nil unless length.to_i >= 1 && from + length.to_i <= items.size

      items[from, length.to_i]
    end

    def round(number, scale, mode)
      return nil unless scale.to_i.between?(-6111, 6176)

      Number.result(big(number).round(scale.to_i, mode))
    end

    # Varargs functions that also take one list (`min(1, 2)`, `min([1, 2])`).
    def list_or_varargs(name, &body)
      define(name, :list, &body)
      define(name, [:rest, :any]) { |*items| body.call(items) } # rubocop:disable Performance/RedundantBlockCall -- becomes a method
    end

    def compare_all(list)
      return nil if list.empty?

      yield list
    end

    # A regular expression from an XPath pattern and flags (DMN 1.5 Table 74
    # footnote 2, XQuery 1.0 and XPath 2.0 Functions and Operators 7.6):
    # without `m`, `^` and `$` match only at the start and end of the input.
    def regexp(pattern, flags)
      flags ||= ""
      raise RegexpError, "bad flags #{flags}" unless flags.match?(/\A[smixq]*\z/)

      source = flags.include?("q") ? Regexp.escape(pattern) : xpath_source(pattern, flags)
      options = 0
      options |= Regexp::MULTILINE if flags.include?("s")
      options |= Regexp::IGNORECASE if flags.include?("i")
      timeout = FEEL.config.regexp_timeout
      timeout && REGEXP_TIMEOUTS ? Regexp.new(source, options, timeout: timeout) : Regexp.new(source, options)
    end

    # Whether Ruby's regular expressions take a timeout (3.2 and later).
    REGEXP_TIMEOUTS = defined?(Regexp::TimeoutError) ? true : false

    def timed_out?(error)
      REGEXP_TIMEOUTS && error.is_a?(Regexp::TimeoutError)
    end

    def regexp_timed_out
      EvaluationError.new("A regular expression took more than #{FEEL.config.regexp_timeout} seconds to match (FEEL.config.regexp_timeout).")
    end

    # Ruby regexp source for an XPath pattern. Differences handled: without
    # `m`, `^` and `$` match only at the ends of the input; without `s`, `.`
    # matches neither \n nor \r; `x` drops whitespace outside character
    # classes (and nothing else); class subtraction `[a-z-[aeiou]]`; block
    # escapes `\p{IsBasicLatin}`; and `\0`, or a back-reference in a class,
    # are errors.
    def xpath_source(pattern, flags)
      chars = pattern.chars
      chars = remove_whitespace(chars) if flags.include?("x")
      source = +""
      depth = 0
      i = 0
      while i < chars.size
        char = chars[i]
        if char == "\\"
          escape = chars[i + 1].to_s
          raise RegexpError, "bad back-reference" if escape == "0" || (depth.positive? && escape.match?(/\d/))

          if escape.match?(/[pP]/) && chars[i + 2] == "{"
            close = ((i + 3)...chars.size).find { |j| chars[j] == "}" } or raise RegexpError, "bad property"
            name = chars[(i + 3)...close].join
            name = "In_#{name.delete_prefix('Is').gsub(/(?<=[a-z])(?=[A-Z])/, '_')}" if name.start_with?("Is")
            source << "\\#{escape}{#{name}}"
            i = close + 1
          else
            source << char << escape
            i += 2
          end
          next
        end

        if depth.positive? && char == "-" && chars[i + 1] == "["
          source << "&&[^"
          depth += 1
          i += 2
          next
        end

        source << case char
        when "[" then (depth += 1) && "["
        when "]" then (depth -= 1 if depth.positive?) && "]"
        else
          if depth.positive? then char
          elsif char == "^" && !flags.include?("m") then "\\A"
          elsif char == "$" && !flags.include?("m") then "\\z"
          elsif char == "." && !flags.include?("s") then "[^\\n\\r]"
          else char
          end
        end
        i += 1
      end
      source
    end

    def remove_whitespace(chars)
      depth = 0
      chars.each_with_index.filter_map do |char, i|
        escaped = i.positive? && chars[i - 1] == "\\"
        depth += 1 if char == "[" && !escaped
        depth -= 1 if char == "]" && !escaped && depth.positive?
        char unless depth.zero? && char.match?(/[ \t\n\r]/)
      end
    end

    # The replacement for a match, from an XPath replacement string: `$n` a
    # group, `\$` and `\\` the characters. Raises on anything else.
    def replacement(text, match)
      out = +""
      i = 0
      while i < text.size
        char = text[i]
        if char == "\\"
          raise ArgumentError, "bad replacement" unless ["\\", "$"].include?(text[i + 1])

          out << text[i + 1]
          i += 2
        elsif char == "$"
          digits = text[(i + 1)..][/\A\d+/] or raise ArgumentError, "bad replacement"
          # As many digits as make a group number.
          digits = digits.chop while digits.size > 1 && digits.to_i >= match.size
          out << match[digits.to_i].to_s
          i += 1 + digits.size
        else
          out << char
          i += 1
        end
      end
      out
    end

    # FEEL's `range` literal (DMN 1.5 grammar rules 66 and 67): literal
    # endpoints only, either of which may be left out.
    def parse_range(text)
      text = text.strip
      return nil if text.size < 4 || !"[(]".include?(text[0]) || !"[)]".include?(text[-1])

      inner = text[1..-2]
      split = range_separator(inner) or return nil
      low_text = inner[0...split].strip
      high_text = inner[(split + 2)..].strip
      return nil if low_text.empty? && (high_text.empty? || text[0] == "[")
      return nil if high_text.empty? && text[-1] == "]"

      low = range_endpoint(low_text)
      high = range_endpoint(high_text)
      return nil if low == :invalid || high == :invalid

      if low_text.empty?
        FEEL::Range.from_operator(text[-1] == "]" ? "<=" : "<", high)
      elsif high_text.empty?
        FEEL::Range.from_operator(text[0] == "[" ? ">=" : ">", low)
      else
        return nil unless Kind.of(low) == Kind.of(high) && low <= high

        FEEL::Range.new(low, high, text[0] == "[", text[-1] == "]")
      end
    end

    # The position of `..` outside string literals.
    def range_separator(text)
      quoted = false
      i = 0
      while i < text.size - 1
        if text[i] == "\\" then i += 1
        elsif text[i] == '"' then quoted = !quoted
        elsif !quoted && text[i, 2] == ".."
          return i
        end
        i += 1
      end
      nil
    end

    LITERAL_ENDPOINTS = [AST::NumericLiteral, AST::StringLiteral, AST::DateTimeLiteral, AST::AtLiteral].freeze

    def range_endpoint(text)
      return nil if text.empty?

      tree = Parser.parse(text)
      literal = LITERAL_ENDPOINTS.any? { |kind| tree.is_a?(kind) } || text.match?(/\A-\s*[\d.]/)
      literal ? tree.eval({}) : :invalid
    rescue SyntaxError
      :invalid
    end

    def context_key(context, key)
      return key if context.key?(key)

      symbol = key.to_sym
      context.key?(symbol) ? symbol : key
    end

    def context_put(context, keys, value)
      return nil if keys.empty?

      key = context_key(context, keys.first)
      value = context_put(context[key], keys[1..], value) if keys.size > 1
      return nil if keys.size > 1 && value.nil?

      context.merge(key => value)
    end

    # A value as text: a number as "3.5", lists and contexts as FEEL writes
    # them, with the strings inside quoted.
    def text(value)
      case value
      when nil then "null"
      when String then "\"#{value.gsub(/["\\]/) { "\\#{_1}" }}\""
      when Array then "[#{value.map { |item| text(item) }.join(', ')}]"
      when Hash then "{#{value.map { |key, item| "#{key}: #{text(item)}" }.join(', ')}}"
      when Date then Temporal.date_text(value)
      else number?(value) ? Number.to_text(value) : value.to_s
      end
    end

    def define(name, *types, &body)
      (functions[name] ||= Builtin.new(name)).overload(types, body)
    end

    def functions
      @functions ||= {}
    end
  end
end

require "feel/builtins/conversion"
require "feel/builtins/strings"
require "feel/builtins/lists"
require "feel/builtins/numbers"
require "feel/builtins/temporal"
require "feel/builtins/ranges"
require "feel/builtins/contexts"
require "feel/builtins/misc"

FEEL::Builtins.functions.freeze
