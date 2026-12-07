# frozen_string_literal: true

module FEEL
  module AST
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

      # Only true takes the then branch: false, null and anything else the
      # else branch.
      def eval(context = {})
        if @condition.eval(context) == true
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

        Limits.check((end_val - start_val).to_i.abs + 1) # before the list is made; its items count as they're used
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
        @partial = return_expr.mentions?("partial")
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

        Limits.step(values.size)
        values.each do |value|
          inner_ctx = Scope.new({ var_name => value }, context)
          if index < @iterators.length - 1
            return nil if iterate(inner_ctx, index + 1, results).nil?
          else
            # `partial` is the results so far; copied for each item only when
            # the expression reads it, which would otherwise make the loop
            # quadratic.
            inner_ctx = Scope.new({ "partial" => results.dup }, inner_ctx) if @partial
            results << @return_expr.eval(inner_ctx)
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
        @quantifier == "some" ? Logic.any(results) : Logic.all(results)
      end

      private

      def collect_results(context, iterators, index)
        var_name, list_expr = iterators[index]
        values = list_expr.eval(context)
        return nil if values.nil?
        return nil unless values.is_a?(Array)

        Limits.step(values.size)
        if index < iterators.length - 1
          values.flat_map do |value|
            inner_ctx = Scope.new({ var_name => value }, context)
            result = collect_results(inner_ctx, iterators, index + 1)
            return nil if result.nil?
            result
          end
        else
          values.map do |value|
            inner_ctx = Scope.new({ var_name => value }, context)
            @expression.eval(inner_ctx)
          end
        end
      end
    end
  end
end
