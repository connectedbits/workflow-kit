# frozen_string_literal: true

module FEEL
  module AST
    class QualifiedName < Node
      attr_reader :names, :text

      def initialize(names, text)
        @names = names
        @text = text
      end

      def references_input?
        @names == ["?"]
      end

      def mentions?(name)
        @names.first == name
      end

      # A name in scope that contains a dot, like a DMN parameter named
      # `Person.Gender`, is read whole before being read as a path.
      def eval(context = {})
        head_name = @names.first

        if @names.length > 1 && (context.key?(@text) || context.key?(@text.to_sym))
          context_get(context, @text)
        elsif @names.length == 1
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
        if context.key?(key)
          context[key]
        elsif context.key?(key.to_sym)
          context[key.to_sym]
        else
          raise_evaluation_error(@text, root) if FEEL.config.strict
          nil
        end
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
        Limits.step(items.size)
        # The expression is an index if it is a number for the first item
        # (or, for an empty list, with no item).
        first = items.empty? ? number_or_nil { @expression.eval(context) } : @expression.eval(item_scope(context, items.first))
        return index(value, items, first) if first.is_a?(Numeric) && !Value::ACTIVE_SUPPORT_DURATION.(first)

        items.select { |item| @expression.eval(item_scope(context, item)) == true }
      end

      private

      # The scope of the filter for an item: `item`, then the item's own
      # entries when it is a context, so `[{x: 1}][x = 1]` works and a
      # context with an `item` entry keeps it.
      def item_scope(context, item)
        scope = Scope.new({ "item" => item }, context)
        item.is_a?(Hash) ? Scope.new(item.transform_keys(&:to_s), scope) : scope
      end

      # 1 is the first item, -1 the last; anything else out of range is null.
      # A value that isn't a list is its own first item.
      def index(value, items, position)
        return nil unless position == position.to_i

        return (position == 1 ? value : nil) unless value.is_a?(Array)

        index = Builtins.index(position, items.size)
        items[index] if index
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

      # The target, and the filters among the steps.
      def children
        [target] + names.grep(Node)
      end

      def eval(context = {})
        access_path(@target.eval(context), @names, context)
      end
    end
  end
end
