# frozen_string_literal: true

module FEEL
  module AST
    class Node
      def children
        []
      end

      # Whether this node, or any node under it, refers to the unary test input `?`.
      def references_input?
        children.any? { |child| child.is_a?(Node) && child.references_input? }
      end

      def qualified_names_in_context(hash = {}, prefix = "", qualified_names = Set.new)
        hash.each do |key, value|
          new_prefix = prefix.empty? ? "#{key}" : "#{prefix}.#{key}"
          if value.is_a?(Hash)
            qualified_names_in_context(value, new_prefix, qualified_names)
          else
            qualified_names.add(new_prefix)
          end
        end if hash

        qualified_names.to_a
      end

      # A path (`e.a.b`), one property at a time.
      # Applies path steps: property names, and filters, which need the
      # context of the expression.
      def access_path(result, steps, context = {})
        steps.inject(result) do |value, step|
          step.is_a?(Node) ? step.apply(value, context) : access_property(value, step)
        end
      end

      def access_property(result, property_name)
        case result
        when DateTime
          case property_name
          when "year" then result.year
          when "month" then result.month
          when "day" then result.day
          when "weekday" then result.cwday
          when "hour" then result.hour
          when "minute" then result.min
          when "second" then result.sec
          end
        when Date
          case property_name
          when "year" then result.year
          when "month" then result.month
          when "day" then result.day
          when "weekday" then result.cwday
          end
        when Time
          case property_name
          when "hour" then result.hour
          when "minute" then result.min
          when "second" then result.sec
          when "time offset" then result.utc_offset
          when "timezone" then result.zone
          end
        when FEEL::Range
          case property_name
          when "start" then result.start
          when "end" then result.end
          when "start included" then result.start_included
          when "end included" then result.end_included
          end
        when ActiveSupport::Duration
          case property_name
          when "years" then result.parts[:years] || 0
          when "months" then result.parts[:months] || 0
          when "days" then result.parts[:days] || 0
          when "hours" then result.parts[:hours] || 0
          when "minutes" then result.parts[:minutes] || 0
          when "seconds" then result.parts[:seconds] || 0
          end
        when Hash
          if result.key?(property_name.to_sym)
            result[property_name.to_sym]
          else
            result[property_name]
          end
        when Array
          # A path on a list of contexts maps over its items, so
          # `[{x: 1}, {x: 2}].x` is `[1, 2]` (DMN 1.5 section 10.3.2.5).
          result.map { |item| access_property(item, property_name) unless item.is_a?(Array) }
        end
      end

      def raise_evaluation_error(missing_name, ctx = {})
        names = qualified_names_in_context(ctx)
        checker = DidYouMean::SpellChecker.new(dictionary: names)
        guess = checker.correct(missing_name)
        suffix = " Did you mean #{guess.first}?" unless guess.empty?
        raise EvaluationError.new("Identifier #{missing_name} not found.#{suffix}")
      end
    end

    class NullLiteral < Node
      def eval(_context = {})
        nil
      end
    end

    class BooleanLiteral < Node
      attr_reader :value

      def initialize(value)
        @value = value
      end

      def eval(_context = {})
        @value
      end
    end

    class NumericLiteral < Node
      attr_reader :text

      def initialize(text)
        @text = text
      end

      # A decimal, never a Float: 0.1 is exactly one tenth.
      def eval(_context = {})
        Number.result(@text.match?(/[.eE]/) ? BigDecimal(@text) : @text.to_i)
      end
    end

    class StringLiteral < Node
      attr_reader :value

      def initialize(value)
        @value = value
      end

      def eval(_context = {})
        @value
      end
    end

    class AtLiteral < Node
      attr_reader :string_value

      def initialize(string_value)
        @string_value = string_value
      end

      def eval(_context = {})
        return nil if @string_value.nil?
        case @string_value
        when /\AP/
          ActiveSupport::Duration.parse(@string_value)
        when /\A\d{4}-\d{2}-\d{2}T/
          DateTime.parse(@string_value)
        when /\A\d{4}-\d{2}-\d{2}\z/
          Date.parse(@string_value)
        when /\A\d{2}:\d{2}/
          Time.parse(@string_value)
        end
      end
    end

    class QualifiedName < Node
      attr_reader :names, :text

      def initialize(names, text)
        @names = names
        @text = text
      end

      def references_input?
        @names == ["?"]
      end

      def eval(context = {})
        head_name = @names.first

        if @names.length == 1
          context_get(context, head_name)
        else
          initial_value = context_get(context, head_name)
          @names[1..].inject(initial_value) do |value, key|
            return nil unless value
            if value.respond_to?(:key?)
              context_get(value, key, root: context)
            else
              access_property(value, key)
            end
          end
        end
      end

      def context_get(context, key, root: :nil)
        root = context if root == :nil
        if context.key?(key.to_sym)
          context[key.to_sym]
        elsif context.key?(key)
          context[key]
        else
          raise_evaluation_error(@text, root) if FEEL.config.strict
          nil
        end
      end
    end

    # Type-checked arithmetic. DMN 1.5 Tables 57 and 59: "if input values are
    # not of the listed types, the result is null." Each operator only runs on
    # the operand type pairs those tables list and returns nil for any other.
    module Arithmetic
      module_function

      # The FEEL type of a Ruby value, as far as arithmetic cares. Duration is
      # checked before Numeric because ActiveSupport::Duration claims to be a
      # Numeric through is_a?, and DateTime before Date since it's a subclass.
      # A TimeWithZone (a Rails timestamp, or a date plus a time duration) is an
      # instant, so it counts as a date and time; time("10:00") is a plain Time.
      def type_of(value)
        case value
        when ActiveSupport::Duration then :duration
        when Numeric then :number
        when String then :string
        when DateTime, ActiveSupport::TimeWithZone then :date_time
        when Date then :date
        when Time then :time
        end
      end

      def add(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number]
          Number.add(left, right)
        when [:string, :string], [:duration, :duration],
             [:date, :duration], [:date_time, :duration], [:time, :duration]
          left + right
        when [:duration, :date], [:duration, :date_time], [:duration, :time]
          # Table 57: addition is commutative for these.
          right + left
        end
      end

      def subtract(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number]
          Number.subtract(left, right)
        when [:duration, :duration],
             [:date, :duration], [:date_time, :duration], [:time, :duration]
          left - right
        when [:date, :date], [:date, :date_time], [:date_time, :date], [:date_time, :date_time]
          # Table 57: a date counts as midnight UTC on that day.
          seconds_between(left.to_datetime, right.to_datetime)
        when [:time, :time]
          seconds_between(left, right)
        end
      end

      # The days and time duration from right to left. DateTime differences
      # are Rational days and Time differences Float seconds.
      def seconds_between(left, right)
        difference = left - right
        days_and_time(left.is_a?(DateTime) ? difference * 86_400 : difference)
      end

      # Which of FEEL's two duration types a duration is, by the parts it
      # holds: :years_and_months, :days_and_time, or nil for a value that
      # isn't a duration or mixes the two. A duration with no parts is a
      # plain count of seconds.
      def duration_kind(value)
        return unless value.is_a?(ActiveSupport::Duration)

        keys = value.parts.keys
        if keys.any? && (keys - %i[years months]).empty?
          :years_and_months
        elsif (keys - %i[weeks days hours minutes seconds]).empty?
          :days_and_time
        end
      end

      # A days and time duration of the given seconds, split into days, hours,
      # minutes and seconds. ActiveSupport::Duration.build would split long
      # spans into months and years, which makes them years and months.
      def days_and_time(seconds)
        sign = seconds.negative? ? -1 : 1
        days, rest = seconds.abs.divmod(86_400)
        hours, rest = rest.divmod(3600)
        minutes, rest = rest.divmod(60)
        parts = { days: days, hours: hours, minutes: minutes, seconds: rest }
        duration(seconds, parts, sign, :seconds)
      end

      # A years and months duration of the given months.
      def years_and_months(months)
        sign = months.negative? ? -1 : 1
        years, rest = months.abs.divmod(12)
        seconds = (years * ActiveSupport::Duration::SECONDS_PER_YEAR) +
                  (rest * ActiveSupport::Duration::SECONDS_PER_MONTH)
        duration(sign * seconds, { years: years, months: rest }, sign, :months)
      end

      # Builds a duration from non-negative parts, dropping the zero ones but
      # keeping the smallest when all are zero.
      def duration(value, parts, sign, smallest)
        parts = parts.reject { |_, amount| amount.zero? }.transform_values { |amount| sign * whole(amount) }
        parts = { smallest => 0 } if parts.empty?
        ActiveSupport::Duration.new(whole(value), parts)
      end

      # An Integer when the number is whole, otherwise a Float.
      def whole(number)
        number == number.to_i ? number.to_i : number.to_f
      end

      def multiply(left, right)
        case [type_of(left), type_of(right)]
        when [:number, :number]
          Number.multiply(left, right)
        # Durations get Integers and Floats, as before decimals (see Number).
        when [:duration, :number]
          left * Number.external(right)
        when [:number, :duration]
          right * Number.external(left)
        end
      end

      def divide(left, right)
        # Table 59: dividing by zero is null.
        return if right.respond_to?(:zero?) && right.zero?

        case [type_of(left), type_of(right)]
        when [:number, :number]
          Number.divide(left, right)
        when [:duration, :duration]
          left / right
        when [:duration, :number]
          divide_duration(left, Number.external(right))
        end
      end

      # ActiveSupport drops a duration's parts when dividing it, and divides
      # integers with truncation, so rebuild it as the same type of duration.
      def divide_duration(duration, number)
        case duration_kind(duration)
        when :years_and_months
          years_and_months(((duration.parts[:years] || 0) * 12 + (duration.parts[:months] || 0)).to_r / number)
        when :days_and_time
          days_and_time(duration.value.to_r / number)
        else
          duration / number
        end
      end

      # DMN 1.5 Table 60: the base is a number and the exponent a number in
      # [-999,999,999..999,999,999].
      def power(base, exponent)
        return unless type_of(base) == :number && type_of(exponent) == :number
        return unless exponent.between?(-999_999_999, 999_999_999)

        Number.power(base, exponent)
      end

      # DMN 1.5 Table 62: -e is e * -1, so it applies to numbers and durations.
      def negate(value)
        case type_of(value)
        when :number then Number.negate(value)
        when :duration then -value
        end
      end
    end

    class AdditiveOperation < Node
      attr_reader :head, :ops

      def initialize(head, ops)
        @head = head
        @ops = ops
      end

      def children
        [head] + ops.map(&:last)
      end

      def eval(context = {})
        result = @head.eval(context)
        @ops.each do |op, operand_node|
          operand = operand_node.eval(context)
          result = op == "+" ? Arithmetic.add(result, operand) : Arithmetic.subtract(result, operand)
          return nil if result.nil?
        end
        result
      end
    end

    class MultiplicativeOperation < Node
      attr_reader :head, :ops

      def initialize(head, ops)
        @head = head
        @ops = ops
      end

      def children
        [head] + ops.map(&:last)
      end

      def eval(context = {})
        result = @head.eval(context)
        @ops.each do |op, operand_node|
          operand = operand_node.eval(context)
          result = op.start_with?("*") ? Arithmetic.multiply(result, operand) : Arithmetic.divide(result, operand)
          return nil if result.nil?
        end
        result
      end
    end

    class Exponentiation < Node
      attr_reader :base, :exponent

      def initialize(base, exponent)
        @base = base
        @exponent = exponent
      end

      def children
        [base, exponent]
      end

      def eval(context = {})
        Arithmetic.power(@base.eval(context), @exponent.eval(context))
      end
    end

    class ArithmeticNegation < Node
      attr_reader :expression

      def initialize(expression)
        @expression = expression
      end

      def children
        [expression]
      end

      def eval(context = {})
        Arithmetic.negate(@expression.eval(context))
      end
    end

    class Comparison < Node
      attr_reader :left, :operator, :right

      def initialize(left, operator, right)
        @left = left
        @operator = operator
        @right = right
      end

      def children
        [left, right]
      end

      def eval(context = {})
        Comparison.compare(@operator, @left.eval(context), @right.eval(context))
      end

      def self.compare(operator, left_val, right_val)
        case operator
        when "<"
          return nil if left_val.nil? || right_val.nil?
          left_val < right_val
        when "<="
          return nil if left_val.nil? || right_val.nil?
          left_val <= right_val
        when ">="
          return nil if left_val.nil? || right_val.nil?
          left_val >= right_val
        when ">"
          return nil if left_val.nil? || right_val.nil?
          left_val > right_val
        when "!=" then left_val != right_val
        when "=" then left_val == right_val
        end
      end
    end

    class Disjunction < Node
      attr_reader :head, :tail

      def initialize(head, tail)
        @head = head
        @tail = tail
      end

      def children
        [head, tail]
      end

      def eval(context = {})
        a = @head.eval(context)
        return true if a == true
        b = @tail.eval(context)
        return true if b == true
        # Anything that isn't a boolean (null, 5, "x") counts as null.
        a == false && b == false ? false : nil
      end
    end

    # `value between low and high` is `value >= low and value <= high`
    # (DMN 1.5 grammar rule 49.b), with the value evaluated once.
    class Between < Node
      attr_reader :value, :low, :high

      def initialize(value, low, high)
        @value = value
        @low = low
        @high = high
      end

      def children
        [value, low, high]
      end

      def eval(context = {})
        value = @value.eval(context)
        Conjunction.combine(Comparison.compare(">=", value, @low.eval(context)),
          -> { Comparison.compare("<=", value, @high.eval(context)) })
      end
    end

    class Conjunction < Node
      attr_reader :head, :tail

      def initialize(head, tail)
        @head = head
        @tail = tail
      end

      def children
        [head, tail]
      end

      def eval(context = {})
        Conjunction.combine(@head.eval(context), -> { @tail.eval(context) })
      end

      # Three-valued and: `tail` is a lambda, evaluated only when `a` isn't
      # false.
      def self.combine(a, tail)
        return false if a == false
        b = tail.call
        return false if b == false
        # Anything that isn't a boolean (null, 5, "x") counts as null.
        a == true && b == true ? true : nil
      end
    end

    class IfExpression < Node
      attr_reader :condition, :true_case, :false_case

      def initialize(condition, true_case, false_case)
        @condition = condition
        @true_case = true_case
        @false_case = false_case
      end

      def children
        [condition, true_case, false_case]
      end

      def eval(context = {})
        if @condition.eval(context)
          @true_case.eval(context)
        else
          @false_case.eval(context)
        end
      end
    end

    class IterationRange < Node
      attr_reader :start_expr, :end_expr

      def initialize(start_expr, end_expr)
        @start_expr = start_expr
        @end_expr = end_expr
      end

      def children
        [start_expr, end_expr]
      end

      # Steps by 1, or by 1 day for dates (DMN 1.5), up or down depending on
      # which endpoint is larger.
      def eval(context = {})
        start_val = endpoint(@start_expr.eval(context))
        end_val = endpoint(@end_expr.eval(context))
        return nil if start_val.nil? || end_val.nil?
        return nil unless start_val.is_a?(Date) == end_val.is_a?(Date)
        if start_val <= end_val
          start_val.upto(end_val).to_a
        else
          start_val.downto(end_val).to_a
        end
      end

      private

      # Range endpoints must be whole numbers or dates; anything else makes the range null.
      def endpoint(value)
        return value if value.is_a?(Integer) || value.is_a?(Date)
        value.to_i if value.is_a?(Numeric) && value.finite? && value == value.to_i
      end
    end

    class ForExpression < Node
      attr_reader :iterators, :return_expr

      def initialize(iterators, return_expr)
        @iterators = iterators
        @return_expr = return_expr
      end

      def children
        iterators.map(&:last) + [return_expr]
      end

      def eval(context = {})
        results = []
        iterate(context, 0, results) && results
      end

      private

      # Appends each result to `results`, which is shared across all iterators,
      # so `partial` holds every result so far, not just the innermost loop's.
      # Returns nil if any iteration context isn't a list. The spec doesn't
      # convert a single value to a one-item list here, and feelin and
      # feel-scala both return null for `for x in 1 return x`.
      def iterate(context, index, results)
        var_name, list_expr = @iterators[index]
        values = list_expr.eval(context)
        return nil unless values.is_a?(Array)

        values.each do |value|
          inner_ctx = context.merge(var_name => value, var_name.to_sym => value)
          if index < @iterators.length - 1
            return nil if iterate(inner_ctx, index + 1, results).nil?
          else
            partial = results.dup
            results << @return_expr.eval(inner_ctx.merge(partial: partial, "partial" => partial))
          end
        end
      end
    end

    class QuantifiedExpression < Node
      attr_reader :quantifier, :iterators, :expression

      def initialize(quantifier, iterators, expression)
        @quantifier = quantifier
        @iterators = iterators
        @expression = expression
      end

      def children
        iterators.map(&:last) + [expression]
      end

      def eval(context = {})
        results = collect_results(context, @iterators, 0)
        return nil if results.nil?
        if @quantifier == "some"
          fold_or(results)
        else
          fold_and(results)
        end
      end

      private

      def fold_or(results)
        result = false
        results.each do |r|
          return true if r == true
          result = nil if r.nil? || (r != false && r != true)
        end
        result
      end

      def fold_and(results)
        result = true
        results.each do |r|
          return false if r == false
          result = nil if r.nil? || (r != false && r != true)
        end
        result
      end

      def collect_results(context, iterators, index)
        var_name, list_expr = iterators[index]
        values = list_expr.eval(context)
        return nil if values.nil?
        return nil unless values.is_a?(Array)

        if index < iterators.length - 1
          values.flat_map do |value|
            inner_ctx = context.merge(var_name => value, var_name.to_sym => value)
            result = collect_results(inner_ctx, iterators, index + 1)
            return nil if result.nil?
            result
          end
        else
          values.map do |value|
            inner_ctx = context.merge(var_name => value, var_name.to_sym => value)
            @expression.eval(inner_ctx)
          end
        end
      end
    end

    class InExpression < Node
      attr_reader :left, :tests

      def initialize(left, tests)
        @left = left
        @tests = tests
      end

      def children
        [left, *tests]
      end

      # `e in (t1, t2)` (DMN 1.3+ grammar rule 49.d) is treated as
      # `e in t1 or e in t2`, the same `or` expansion Table 55 gives for the
      # list forms of rule 49.c. So null results combine with three-valued
      # `or`, unlike decision-table unary tests, where a null comparison is
      # "no match".
      def eval(context = {})
        left_val = @left.eval(context)
        return nil if left_val.nil?
        results = @tests.map { |test| test.eval(context).call(left_val) }
        return true if results.include?(true)
        return nil if results.any?(&:nil?)
        false
      end
    end

    # Calls a function with positional argument nodes, or NamedArguments.
    # Null if it isn't a function (DMN 1.5 section 10.3.2.13.2).
    def self.invoke(function, name, params, named, context)
      return nil unless function.respond_to?(:call)

      args = if named
        named.bind(Parameters.signatures(name, function), context, name)
      else
        params ? params.map { |param| param.eval(context) } : []
      end
      return nil if args.nil?

      function.call(*args)
    end

    # A call on the value before it, `f(2)(3)` or `(function(a) a)(10)`;
    # null unless that value is a function.
    class Call < Node
      attr_reader :params, :named

      def initialize(params, named = nil)
        @params = params
        @named = named
      end

      def children
        named ? [named] : params
      end

      def apply(function, context)
        AST.invoke(function, "function", @params, @named, context)
      end
    end

    # `function(a, b: number) a + b`, a closure over the scope it's
    # evaluated in.
    class FunctionDefinition < Node
      attr_reader :names, :types, :body

      def initialize(names, types, body)
        @names = names
        @types = types
        @body = body
      end

      def children
        [body]
      end

      def eval(context = {})
        FEEL::Function.new(@names, @types, @body, context)
      end
    end

    class FunctionInvocation < Node
      attr_reader :fn_name, :params, :properties, :named

      # `params` are positional arguments, `named` NamedArguments.
      def initialize(fn_name, params, properties = [], named = nil)
        @fn_name = fn_name
        @params = params
        @properties = properties
        @named = named
      end

      def children
        named ? [named] : (params || [])
      end

      def eval(context = {})
        fn = context[@fn_name.to_sym]

        unless fn
          raise_evaluation_error(@fn_name, context) if FEEL.config.strict
          return nil
        end

        access_path(AST.invoke(fn, @fn_name, @params, @named, context), @properties)
      end
    end

    # A named argument of an invocation: `start position: 3`.
    class NamedArgument < Node
      attr_reader :name, :value

      def initialize(name, value)
        @name = name
        @value = value
      end

      def children
        [value]
      end
    end

    # The named arguments of an invocation.
    class NamedArguments < Node
      attr_reader :arguments

      def initialize(arguments)
        @arguments = arguments
      end

      def children
        arguments
      end

      # The positional arguments, for the first of `signatures` that fits the
      # names given, or nil (null) when none does; strict mode raises then.
      def bind(signatures, context, function_name)
        values = @arguments.to_h { |argument| [argument.name, argument.value.eval(context)] }
        args = Parameters.bind(signatures || [], values)
        if args.nil? && FEEL.config.strict
          raise EvaluationError, "#{function_name} has no parameters named #{values.keys.join(", ")}"
        end
        args
      end
    end

    class DateTimeLiteral < Node
      attr_reader :keyword, :args, :properties, :named

      # `args` are positional arguments, `named` NamedArguments.
      def initialize(keyword, args, properties = [], named = nil)
        @keyword = keyword
        @args = args
        @properties = properties
        @named = named
      end

      def children
        named ? [named] : args
      end

      def eval(context = {})
        values = if @named
          @named.bind(Parameters::BUILTINS[@keyword], context, @keyword)
        else
          @args.map { |arg| arg.eval(context) }
        end
        return nil if values.nil? || values.empty?

        head_val = values.first
        return nil if head_val.nil?
        already_temporal = head_val.is_a?(ActiveSupport::Duration) || head_val.is_a?(DateTime) || head_val.is_a?(Date) || head_val.is_a?(Time)

        result = already_temporal ? head_val : case @keyword
        when "date and time"
          DateTime.parse(head_val)
        when "date"
          Date.parse(head_val)
        when "time"
          Time.parse(head_val)
        when "duration"
          if values.length > 1
            tail_val = values[1]
            (Date.parse(tail_val) - Date.parse(head_val)).to_i.days
          else
            ActiveSupport::Duration.parse(head_val)
          end
        end

        access_path(result, @properties)
      end
    end

    # A path on any other expression, e.g. `{a: 1}.a` or `(x).a.b`.
    # A filter or index on a value: `l[item > 2]`, `l[1]`, `l[-1]`
    # (DMN 1.5 Table 68). A value that isn't a list counts as a list of one.
    class Filter < Node
      attr_reader :expression

      def initialize(expression)
        @expression = expression
      end

      def children
        [expression]
      end

      def apply(value, context)
        return nil if value.nil?

        items = value.is_a?(Array) ? value : [value]
        # The expression is an index if it is a number for the first item
        # (or, for an empty list, with no item).
        first = items.empty? ? number_or_nil { @expression.eval(context) } : @expression.eval(item_scope(context, items.first))
        return index(value, items, first) if first.is_a?(Numeric) && !first.is_a?(ActiveSupport::Duration)

        items.select { |item| @expression.eval(item_scope(context, item)) == true }
      end

      private

      # The scope of the filter for an item: `item`, then the item's own
      # entries when it is a context, so `[{x: 1}][x = 1]` works and a
      # context with an `item` entry keeps it.
      def item_scope(context, item)
        scope = context.merge("item" => item, item: item)
        item.is_a?(Hash) ? scope.merge(item) : scope
      end

      # 1 is the first item, -1 the last; anything else out of range is null.
      # A value that isn't a list is its own first item.
      def index(value, items, position)
        return nil unless position == position.to_i

        position = position.to_i
        return (position == 1 ? value : nil) unless value.is_a?(Array)
        return nil if position.zero? || position.abs > items.size

        position.positive? ? items[position - 1] : items[position]
      end

      # The expression without an item, for an empty list, when it can be
      # evaluated at all.
      def number_or_nil
        yield
      rescue EvaluationError
        nil
      end
    end

    class PathExpression < Node
      attr_reader :target, :names

      def initialize(target, names)
        @target = target
        @names = names
      end

      def children
        [target]
      end

      def eval(context = {})
        access_path(@target.eval(context), @names, context)
      end
    end

    class List < Node
      attr_reader :entries

      def initialize(entries)
        @entries = entries
      end

      def children
        entries
      end

      def eval(context = {})
        @entries.map { |e| e.eval(context) }
      end
    end

    class Context < Node
      attr_reader :entries

      def initialize(entries)
        @entries = entries
      end

      def children
        entries.map(&:last)
      end

      # Keys are a name (a plain string), a string literal or null. Later entries
      # can refer to earlier keys. A key given twice makes the context null
      # (DMN TCK 0057-feel-context).
      def eval(context = {})
        keys = @entries.map { |key, _| key.is_a?(Node) ? key.eval : key }
        return nil if keys.uniq.size < keys.size

        keys.zip(@entries.map(&:last)).inject({}) do |hash, (key, value)|
          hash.merge(key => value.eval(context.merge(hash)))
        end
      end
    end

    # Whether a value matches a test's endpoint: it equals it, is in it when
    # it is a range, or, when it is a list, matches one of its members
    # (`x in [1, 2]`, `x in [[1..2], [5..6]]`).
    def self.matches?(input, endpoint)
      return endpoint.include?(input) == true if endpoint.is_a?(FEEL::Range)
      return true if input == endpoint

      endpoint.is_a?(Array) && endpoint.any? do |member|
        member.is_a?(FEEL::Range) ? member.include?(input) == true : member == input
      end
    end

    class SimplePositiveUnaryTest < Node
      attr_reader :operator, :endpoint

      def initialize(operator, endpoint)
        @operator = operator
        @endpoint = endpoint
      end

      def children
        [endpoint]
      end

      def eval(context = {})
        if @operator.nil? && @endpoint.references_input?
          return ->(input) { @endpoint.eval(context.merge("?" => input)) }
        end

        endpoint_val = @endpoint.eval(context)

        case @operator
        when *FEEL::Range::OPERATORS
          # A range, `< 10`, which is its own test.
          FEEL::Range.from_operator(@operator, endpoint_val)
        when "not"
          ->(input) { !AST.matches?(input, endpoint_val) }
        else
          ->(input) { AST.matches?(input, endpoint_val) }
        end
      end

    end

    class ExpressionUnaryTest < Node
      attr_reader :expression

      def initialize(expression)
        @expression = expression
      end

      def children
        [expression]
      end

      # With `?`, the expression is the test. Without it, a boolean result is the
      # test (`x > 5`), and any other value is compared with the input, a list
      # matching any of its members (`[1, 2]`).
      def eval(context = {})
        return ->(input) { @expression.eval(context.merge("?" => input)) } if @expression.references_input?

        value = @expression.eval(context)
        ->(input) { value == true || value == false ? value : AST.matches?(input, value) }
      end
    end

    class Interval < Node
      attr_reader :start_token, :first, :second, :end_token

      def initialize(start_token, first, second, end_token)
        @start_token = start_token
        @first = first
        @second = second
        @end_token = end_token
      end

      def children
        [first, second]
      end

      def eval(context = {})
        FEEL::Range.new(@first.eval(context), @second.eval(context), @start_token == "[", @end_token == "]")
      end
    end

    class SimpleUnaryTests < Node
      attr_reader :tests, :negated

      def initialize(tests, negated: false)
        @tests = tests
        @negated = negated
      end

      def children
        tests || []
      end

      def eval(context = {})
        if @tests
          test_lambdas = @tests.map { |t| t.eval(context) }
          if @negated
            ->(input) { !test_lambdas.any? { |test| test.call(input) } }
          else
            ->(input) { test_lambdas.any? { |test| test.call(input) } }
          end
        else
          ->(_input) { true }
        end
      end
    end

    # `e instance of t` (DMN 1.5 grammar rule 51; Table 61). A type that
    # can't be mapped to the type lattice gives null. A null value is only
    # an instance of Null. Otherwise the value's type must conform to `t`.
    class InstanceOf < Node
      attr_reader :expression, :type

      def initialize(expression, type)
        @expression = expression
        @type = type
      end

      def children
        [expression]
      end

      def eval(context = {})
        return nil unless type.mapped?

        value = expression.eval(context)
        return type.null? if value.nil?

        type.conforms?(value)
      end
    end

    # A type from `instance of` (DMN 1.5 grammar rule 52). Conformance follows
    # the type lattice (DMN 1.5 Section 10.3.2.9): Null conforms to every type,
    # every type conforms to Any, and list, range and context types conform by
    # their parameters.
    class TypeExpression
      # Numbers, strings and temporal values are classified the way arithmetic
      # classifies them (see Arithmetic.type_of), so a duration isn't a number
      # and a Rails timestamp is a date and time.
      NAMED = {
        "Any"                       => ->(_value) { true },
        "Null"                      => ->(_value) { false },
        "number"                    => ->(value) { Arithmetic.type_of(value) == :number },
        "string"                    => ->(value) { Arithmetic.type_of(value) == :string },
        "boolean"                   => ->(value) { value == true || value == false },
        "date"                      => ->(value) { Arithmetic.type_of(value) == :date },
        "time"                      => ->(value) { Arithmetic.type_of(value) == :time },
        "date and time"             => ->(value) { Arithmetic.type_of(value) == :date_time },
        "days and time duration"    => ->(value) { Arithmetic.duration_kind(value) == :days_and_time },
        "years and months duration" => ->(value) { Arithmetic.duration_kind(value) == :years_and_months },
      }.freeze

      # A name the lattice doesn't have, such as an item definition FEEL
      # can't see, or `list` without its parameter.
      def self.named(name)
        check = NAMED[name]
        check ? new(name, &check) : new(name, mapped: false)
      end

      def self.list(element_type)
        return element_type unless element_type.mapped?

        new("list<#{element_type.name}>") do |value|
          value.is_a?(Array) && value.all? { |element| element_type.accepts?(element) }
        end
      end

      def self.range(point_type)
        return point_type unless point_type.mapped?

        new("range<#{point_type.name}>") do |value|
          value.is_a?(FEEL::Range) && [value.start, value.end].compact.all? { |point| point_type.accepts?(point) }
        end
      end

      # FEEL has no function values of its own, so this only matches a Ruby
      # Proc passed in as a variable, and can't check its parameter or
      # return types.
      def self.function(parameter_types, return_type)
        name = "function<#{parameter_types.map(&:name).join(', ')}>->#{return_type.name}"
        new(name) { |value| value.is_a?(Proc) || value.is_a?(FEEL::Function) }
      end

      def self.context(entries)
        unmapped = entries.map(&:last).find { |entry_type| !entry_type.mapped? }
        return unmapped if unmapped

        name = "context<#{entries.map { |key, entry_type| "#{key}: #{entry_type.name}" }.join(', ')}>"
        new(name) do |value|
          value.is_a?(Hash) && entries.all? do |key, entry_type|
            stored_key = [key, key.to_sym].find { |k| value.key?(k) }
            stored_key && entry_type.accepts?(value[stored_key])
          end
        end
      end

      attr_reader :name

      def initialize(name, mapped: true, &check)
        @name = name
        @mapped = mapped
        @check = check
      end

      def mapped?
        @mapped
      end

      def null?
        name == "Null"
      end

      # Whether a non-null value's type conforms to this one.
      def conforms?(value)
        @check.call(value)
      end

      # Like conforms?, but for a value inside a list, range or context,
      # where null (type Null) conforms to every type.
      def accepts?(value)
        value.nil? || conforms?(value)
      end
    end
  end
end
