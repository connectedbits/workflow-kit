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
        @overloads.each do |overload|
          converted = Builtins.bind(overload.types, args)
          next unless converted

          return overload.body.call(*converted)
        end
        nil
      # Math::DomainError is an ArgumentError, FloatDomainError a RangeError.
      rescue ArgumentError, TypeError, NoMethodError, ZeroDivisionError, RegexpError, RangeError, IndexError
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
      AST::Arithmetic.type_of(value) == :number
    end

    def integer?(value)
      number?(value) && value == value.to_i
    end

    # A BigDecimal, for the math BigDecimal has and Integer lacks.
    def big(number)
      BigDecimal(Number.decimal(number))
    end

    def feel_type(value)
      AST::Arithmetic.type_of(value) || value.class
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
      return false if values.include?(false)

      values.all?(true) ? true : nil
    end

    def any(*values)
      return true if values.include?(true)

      values.all?(false) ? false : nil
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
      Regexp.new(source, options)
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
        return nil unless AST::Arithmetic.type_of(low) == AST::Arithmetic.type_of(high) && low <= high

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

    # 10.3.4.1 Conversion functions
    define("string", :not_null) do |from|
      from.is_a?(String) ? from : text(from)
    end
    define("number", :string, [:opt, :string_or_null], [:opt, :string_or_null]) do |from, grouping = nil, decimal = nil|
      next nil unless [nil, " ", ",", "."].include?(grouping) && [nil, ".", ","].include?(decimal)
      next nil if grouping && grouping == decimal

      text = grouping ? from.delete(grouping) : from
      text = text.tr(decimal, ".") if decimal
      next nil unless text.match?(/\A-?(\d+(\.\d+)?|\.\d+)([eE][+-]?\d+)?\z/)

      Number.result(BigDecimal(text))
    end
    define("range", :string) { |from| parse_range(from) }

    # 10.3.4.2 Boolean function
    define("not", :any) { |negand| [true, false].include?(negand) ? !negand : nil }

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

    # 10.3.4.4 List functions
    define("list contains", :list, :any) { |list, element| list.include?(element) }
    define("count", :list, &:size)
    list_or_varargs("min") { |list| compare_all(list, &:min) }
    list_or_varargs("max") { |list| compare_all(list, &:max) }
    list_or_varargs("sum") do |list|
      next nil if list.empty? || !numbers?(list)

      list.reduce { |total, n| Number.add(total, n) }
    end
    list_or_varargs("mean") do |list|
      next nil if list.empty? || !numbers?(list)

      Number.divide(list.reduce { |total, n| Number.add(total, n) }, list.size)
    end
    list_or_varargs("all") do |list|
      if list.include?(false) then false
      elsif list.all? { |item| item == true } then true
      end
    end
    list_or_varargs("any") do |list|
      if list.include?(true) then true
      elsif list.all? { |item| item == false } then false
      end
    end
    define("sublist", :list, :number, [:opt, :number]) { |list, start, length = nil| slice(list, start, length) }
    define("append", :list, [:rest, :any]) { |list, *items| list + items }
    define("append", :list) { |list| list }
    define("concatenate", [:rest, :list]) { |*lists| lists.flatten(1) }
    define("insert before", :list, :number, :any) do |list, position, item|
      at = index(position, list.size)
      at && list.dup.insert(at, item)
    end
    define("remove", :list, :number) do |list, position|
      at = index(position, list.size)
      next nil unless at

      list.dup.tap { |copy| copy.delete_at(at) }
    end
    define("list replace", :list, :function, :any) do |list, match, item|
      matched = list.map { |existing| match.call(existing, item) }
      next nil unless matched.all? { |result| [true, false].include?(result) }

      list.zip(matched).map { |existing, replace| replace ? item : existing }
    end
    define("list replace", :list, :number, :any) do |list, position, item|
      at = index(position, list.size)
      at && list.dup.tap { |copy| copy[at] = item }
    end
    define("reverse", :list, &:reverse)
    define("index of", :list, :any) do |list, match|
      list.each_index.select { |i| list[i] == match }.map { |i| i + 1 }
    end
    define("union", [:rest, :list]) { |*lists| lists.flatten(1).uniq }
    define("distinct values", :list, &:uniq)
    # Not in the spec: the items that appear more than once.
    define("duplicate values", :list) { |list| list.select { |item| list.count(item) > 1 }.uniq }
    define("flatten", :list, &:flatten)
    list_or_varargs("product") do |list|
      next nil if list.empty? || !numbers?(list)

      list.reduce { |total, n| Number.multiply(total, n) }
    end
    list_or_varargs("median") do |list|
      next nil if list.empty? || !numbers?(list)

      sorted = list.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : Number.divide(Number.add(sorted[middle - 1], sorted[middle]), 2)
    end
    list_or_varargs("stddev") do |list|
      next nil if list.size < 2 || !numbers?(list)

      numbers = list.map { |n| big(n) }
      digits = Number::PRECISION + 5
      mean = numbers.sum.div(numbers.size, digits)
      variance = numbers.sum { |n| (n - mean)**2 }.div(numbers.size - 1, digits)
      Number.result(variance.sqrt(Number::PRECISION + 5))
    end
    list_or_varargs("mode") do |list|
      next nil unless numbers?(list)
      next [] if list.empty?

      counts = list.tally
      most = counts.values.max
      counts.select { |_, count| count == most }.keys.sort
    end

    # 10.3.4.5 Numeric functions
    define("decimal", :number, :number) { |n, scale| round(n, scale, :half_even) }
    define("floor", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :floor) }
    # 10.3.4.1 Conversion functions: temporal values. A string must be in
    # the form of the literal; other values must be valid dates and times.
    define("date", :string) { |from| Temporal.parse_date(from) }
    define("date", :not_null) do |from|
      case from
      when DateAndTime then from.date
      when Date then from
      end
    end
    define("date", :integer, :integer, :integer) { |year, month, day| Temporal.date(year, month, day) }

    define("date and time", :string) { |from| DateAndTime.parse(from) }
    define("date and time", :not_null) { |from| from if from.is_a?(DateAndTime) }
    define("date and time", :not_null, :not_null) do |date, time|
      date = date.date if date.is_a?(DateAndTime)
      DateAndTime.new(date, time) if date.is_a?(Date) && time.is_a?(TimeOfDay)
    end

    define("time", :string) { |from| TimeOfDay.parse(from) }
    define("time", :not_null) do |from|
      case from
      when DateAndTime then from.time
      when TimeOfDay then from
      # A date counts as UTC midnight (DMN 1.5 section 10.3.2.3.5).
      when Date then TimeOfDay.new(0, 0, 0, 0)
      end
    end
    define("time", :integer, :integer, :number, [:opt, :any]) do |hour, minute, second, offset = nil|
      next nil unless offset.nil? || (offset.is_a?(Duration) && offset.days_time? && offset.value.abs <= 14 * 3600)
      next nil unless hour.between?(0, 23) && minute.between?(0, 59) && second >= 0 && second < 60

      TimeOfDay.new(hour.to_i, minute.to_i, second, offset&.value&.to_i)
    end

    define("duration", :string) { |from| Duration.parse(from) }
    # Not in the spec: the days from one date to another.
    define("duration", :not_null, :not_null) do |from, to|
      from, to = [from, to].map { |value| value.is_a?(String) ? Temporal.parse_date(value) : value }
      AST::Arithmetic.subtract(to, from) if from.is_a?(Date) && to.is_a?(Date)
    end
    define("years and months duration", :not_null, :not_null) do |from, to|
      next nil unless [from, to].all? { |value| value.is_a?(Date) || value.is_a?(DateAndTime) }

      Duration.years_months(Temporal.months_between(from, to))
    end

    define("ceiling", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :ceiling) }
    define("round up", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :up) }
    define("round down", :number, [:opt, :number]) { |n, scale = 0| round(n, scale, :down) }
    define("round half up", :number, :number) { |n, scale| round(n, scale, :half_up) }
    define("round half down", :number, :number) { |n, scale| round(n, scale, :half_down) }
    define("abs", :number_or_duration) do |n|
      number?(n) ? Number.result(big(n).abs) : n.abs
    end
    define("modulo", :number, :number) do |dividend, divisor|
      next nil if divisor.zero?

      Number.result(big(dividend).modulo(big(divisor)))
    end
    define("sqrt", :number) do |n|
      n.negative? ? nil : Number.result(big(n).sqrt(Number::PRECISION + 5))
    end
    define("log", :number) do |n|
      n.positive? ? Number.result(BigMath.log(big(n), Number::PRECISION + 5)) : nil
    end
    define("exp", :number) { |n| Number.result(BigMath.exp(big(n), Number::PRECISION + 5)) }
    define("odd", :integer) { |n| n.to_i.odd? }
    define("even", :integer) { |n| n.to_i.even? }
    # Not in the spec.
    define("random number", :number) { |n| rand(n.to_i) }

    # 10.3.4.7 Range functions (DMN 1.5 Table 78). A point is any value
    # that isn't a range. Comparisons that can't be made, as with an
    # unbounded endpoint, are null, and combine three-valued.
    point = :point
    range = :range
    define("before", point, point) { |a, b| lt(a, b) }
    define("before", point, range) { |p, r| any(lt(p, r.start), all(eq(p, r.start), !r.start_included)) }
    define("before", range, point) { |r, p| any(lt(r.end, p), all(eq(r.end, p), !r.end_included)) }
    define("before", range, range) do |r1, r2|
      any(lt(r1.end, r2.start), all(!r1.end_included || !r2.start_included, eq(r1.end, r2.start)))
    end
    define("after", point, point) { |a, b| lt(b, a) }
    define("after", point, range) { |p, r| any(lt(r.end, p), all(eq(p, r.end), !r.end_included)) }
    define("after", range, point) { |r, p| any(lt(p, r.start), all(eq(r.start, p), !r.start_included)) }
    define("after", range, range) do |r1, r2|
      any(lt(r2.end, r1.start), all(!r1.start_included || !r2.end_included, eq(r1.start, r2.end)))
    end
    define("meets", range, range) { |r1, r2| all(r1.end_included, r2.start_included, eq(r1.end, r2.start)) }
    define("met by", range, range) { |r1, r2| all(r1.start_included, r2.end_included, eq(r1.start, r2.end)) }
    define("overlaps", range, range) do |r1, r2|
      all(any(lt(r2.start, r1.end), all(eq(r1.end, r2.start), r1.end_included, r2.start_included)),
          any(lt(r1.start, r2.end), all(eq(r1.start, r2.end), r1.start_included, r2.end_included)))
    end
    define("overlaps before", range, range) do |r1, r2|
      all(any(lt(r1.start, r2.start), all(eq(r1.start, r2.start), r1.start_included, !r2.start_included)),
          any(lt(r2.start, r1.end), all(eq(r1.end, r2.start), r1.end_included, r2.start_included)),
          any(lt(r1.end, r2.end), all(eq(r1.end, r2.end), !r1.end_included || r2.end_included)))
    end
    define("overlaps after", range, range) do |r1, r2|
      all(any(lt(r2.start, r1.start), all(eq(r2.start, r1.start), r2.start_included, !r1.start_included)),
          any(lt(r1.start, r2.end), all(eq(r2.end, r1.start), r2.end_included, r1.start_included)),
          any(lt(r2.end, r1.end), all(eq(r2.end, r1.end), !r2.end_included || r1.end_included)))
    end
    define("finishes", point, range) { |p, r| all(r.end_included, eq(r.end, p)) }
    define("finishes", range, range) do |r1, r2|
      all(r1.end_included == r2.end_included, eq(r1.end, r2.end),
          any(lt(r2.start, r1.start), all(eq(r1.start, r2.start), !r1.start_included || r2.start_included)))
    end
    define("finished by", range, point) { |r, p| all(r.end_included, eq(r.end, p)) }
    define("finished by", range, range) do |r1, r2|
      all(r1.end_included == r2.end_included, eq(r1.end, r2.end),
          any(lt(r1.start, r2.start), all(eq(r1.start, r2.start), r1.start_included || !r2.start_included)))
    end
    define("includes", range, point) { |r, p| contains(r, p) }
    define("includes", range, range) { |r1, r2| encloses(r1, r2) }
    define("during", point, range) { |p, r| contains(r, p) }
    define("during", range, range) { |r1, r2| encloses(r2, r1) }
    define("starts", point, range) { |p, r| all(eq(r.start, p), r.start_included) }
    define("starts", range, range) do |r1, r2|
      all(eq(r1.start, r2.start), r1.start_included == r2.start_included,
          any(lt(r1.end, r2.end), all(eq(r1.end, r2.end), !r1.end_included || r2.end_included)))
    end
    define("started by", range, point) { |r, p| all(eq(r.start, p), r.start_included) }
    define("started by", range, range) do |r1, r2|
      all(eq(r1.start, r2.start), r1.start_included == r2.start_included,
          any(lt(r2.end, r1.end), all(eq(r2.end, r1.end), !r2.end_included || r1.end_included)))
    end
    define("coincides", point, point) { |a, b| eq(a, b) }
    define("coincides", range, range) do |r1, r2|
      all(eq(r1.start, r2.start), r1.start_included == r2.start_included,
          eq(r1.end, r2.end), r1.end_included == r2.end_included)
    end

    # 10.3.4.8 Temporal built-in functions
    define("day of year", :date, &:yday)
    define("day of week", :date) { |date| date.strftime("%A") }
    define("month of year", :date) { |date| date.strftime("%B") }
    define("week of year", :date, &:cweek)

    # 10.3.4.9 Sort
    define("sort", :list, [:opt, :function]) do |list, precedes = nil|
      next list.sort unless precedes

      list.sort do |a, b|
        if precedes.call(a, b) == true then -1
        elsif precedes.call(b, a) == true then 1
        else 0
        end
      end
    end

    # 10.3.4.10 Context functions
    define("get value", :context, :string) { |context, key| context[context_key(context, key)] }
    define("get entries", :context) do |context|
      context.map { |key, value| { "key" => key.to_s, "value" => value } }
    end
    define("context", :list) do |entries|
      next nil unless entries.all? { |entry| entry.is_a?(Hash) }

      pairs = entries.map do |entry|
        key = entry[context_key(entry, "key")]
        value_key = context_key(entry, "value")
        [key, entry[value_key]] if key.is_a?(String) && entry.key?(value_key)
      end
      next nil if pairs.include?(nil) || pairs.map(&:first).uniq.size < pairs.size

      pairs.to_h
    end
    define("context put", :context, :string, :any) { |context, key, value| context_put(context, [key], value) }
    define("context put", :context, :list, :any) do |context, keys, value|
      keys.all? { |key| key.is_a?(String) } ? context_put(context, keys, value) : nil
    end
    list_or_varargs("context merge") do |contexts|
      next nil unless contexts.all? { |context| context.is_a?(Hash) }

      contexts.reduce({}) { |merged, context| merged.merge(context) }
    end

    # Whether two values are the same element of FEEL's domain: of the same
    # type, and for dates and times with the same offset or zone.
    define("is", :any, [:opt, :any]) do |value1, value2 = nil|
      case value1
      when DateAndTime, TimeOfDay, Duration then value1.same?(value2)
      else feel_type(value1) == feel_type(value2) && value1 == value2
      end
    end

    # Not in the spec.
    define("is defined", :any) { |value| value.nil? ? nil : true }
    define("get or else", :any, :any) { |value, default| value.nil? ? default : value }

    # 10.3.4.11 Miscellaneous functions
    define("now") { DateAndTime.from_ruby(Time.current.to_datetime) }
    define("today") { Date.today }

    functions.freeze
  end
end
