# frozen_string_literal: true

module FEEL
  module AST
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
        Temporal.parse_at(@string_value) unless @string_value.nil?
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
        builtin = Builtins.functions.fetch(@keyword)
        result = if @named
          @named.call(builtin, Parameters::BUILTINS[@keyword], context, @keyword)
        else
          builtin.call(*@args.map { |arg| arg.eval(context) })
        end

        access_path(result, @properties)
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
      # (DMN TCK 0057-feel-context). A function defined in an entry sees
      # itself too, so it can recurse by its name:
      # `{fact: function(n) if n <= 1 then 1 else n * fact(n - 1)}`.
      def eval(context = {})
        keys = @entries.map { |key, _| key.is_a?(Node) ? key.eval : key }
        return nil if keys.uniq.size < keys.size

        keys.zip(@entries.map(&:last)).inject({}) do |hash, (key, value)|
          next hash.merge(key => value.eval(Scope.new(hash, context))) unless value.is_a?(FunctionDefinition)

          own = hash.dup
          function = value.eval(Scope.new(own, context))
          own[key] = function
          hash.merge(key => function)
        end
      end
    end

    # Whether a value matches a test's endpoint: it equals it, is in it when
    # it is a range, or, when it is a list, matches one of its members
    # (`x in [1, 2]`, `x in [[1..2], [5..6]]`).
    def self.matches?(input, endpoint)
      return endpoint.include?(input) == true if endpoint.is_a?(FEEL::Range)
      return true if Comparison.equal(input, endpoint) == true

      endpoint.is_a?(Array) && endpoint.any? do |member|
        member.is_a?(FEEL::Range) ? member.include?(input) == true : Comparison.equal(member, input) == true
      end
    end
  end
end
