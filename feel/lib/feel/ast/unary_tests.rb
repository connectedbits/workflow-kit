# frozen_string_literal: true

module FEEL
  module AST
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
          return ->(input) { @endpoint.eval(Scope.new({ "?" => input }, context)) }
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
        return ->(input) { @expression.eval(Scope.new({ "?" => input }, context)) } if @expression.references_input?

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
          # A test matches only when true. not(...) matches only when every
          # test is false: one that is null makes it null too.
          test_lambdas = @tests.map { |t| t.eval(context) }
          if @negated
            ->(input) { test_lambdas.all? { |test| test.call(input) == false } }
          else
            ->(input) { test_lambdas.any? { |test| test.call(input) == true } }
          end
        else
          ->(_input) { true }
        end
      end
    end
  end
end
