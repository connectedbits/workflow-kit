# frozen_string_literal: true

module FEEL
  module AST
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

      # Values that can't be compared, like 1 < "a", are null.
      def self.compare(operator, left_val, right_val)
        order(operator, left_val, right_val)
      rescue ArgumentError, NoMethodError
        nil
      end

      def self.order(operator, left_val, right_val)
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
        when "!=" then { true => false, false => true }[equal(left_val, right_val)]
        when "=" then equal(left_val, right_val)
        end
      end
      private_class_method :order

      # FEEL equality (DMN 1.5 Tables 52 and 53): null equals only null, and
      # values of different kinds, like 1 and "1" or a years and months and a
      # days and time duration, are null. Lists and contexts are equal when
      # their items are, three-valued.
      def self.equal(left, right)
        return left.nil? && right.nil? if left.nil? || right.nil?

        kind = kind_of(left)
        return nil unless kind == kind_of(right)

        case kind
        when :list
          return false unless left.size == right.size

          all_equal(left.zip(right))
        when :context
          left = left.to_h.transform_keys(&:to_s)
          right = right.to_h.transform_keys(&:to_s)
          return false unless left.keys.sort == right.keys.sort

          all_equal(left.map { |key, value| [value, right[key]] })
        else left == right
        end
      end

      def self.all_equal(pairs)
        results = pairs.map { |a, b| equal(a, b) }
        return false if results.include?(false)

        results.all?(true) ? true : nil
      end
      private_class_method :all_equal

      # A value FEEL doesn't know is its own kind, by its class.
      def self.kind_of(value)
        Kind.of(value) || value.class
      end
      private_class_method :kind_of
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
        Logic.either(@head.eval(context)) { @tail.eval(context) }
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
        Logic.both(Comparison.compare(">=", value, @low.eval(context))) do
          Comparison.compare("<=", value, @high.eval(context))
        end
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
        Logic.both(@head.eval(context)) { @tail.eval(context) }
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
        types = TypeExpression.types_in(context)
        return nil unless type.mapped?(types)

        value = expression.eval(context)
        return type.null? if value.nil?

        type.conforms?(value, types)
      end
    end
  end
end
