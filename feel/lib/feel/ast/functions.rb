# frozen_string_literal: true

module FEEL
  module AST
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

      # `params` are positional arguments, `named` NamedArguments. `path` is
      # the name as a QualifiedName, for a function inside a context,
      # `library.sum(1, 2)`, when no function has the whole name.
      def initialize(fn_name, params, properties = [], named = nil, path: nil)
        @fn_name = fn_name
        @params = params
        @properties = properties
        @named = named
        @path = path if path && path.names.size > 1
      end

      def children
        named ? [named] : (params || [])
      end

      def eval(context = {})
        key = [@fn_name, @fn_name.to_sym].find { |name| context.key?(name) }
        fn = context[key] if key
        fn ||= @path.eval(context) if @path && !key
        # A variable that isn't a function doesn't hide the function of its
        # name: `count([1, 2])` with a `count` in scope still counts.
        fn = LiteralExpression.functions(FEEL.config.functions || {})[@fn_name.to_s] || fn if key && !fn.respond_to?(:call)

        unless fn
          raise_evaluation_error(@fn_name, context) if FEEL.config.strict
          return nil
        end

        return false if testing_a_missing_name?(fn, context)

        access_path(AST.invoke(fn, @fn_name, @params, @named, context), @properties)
      end

      private

      # `is defined(x.y)` in strict mode, with no x or no y: false, as in
      # Camunda, rather than the error a missing name is there.
      def testing_a_missing_name?(function, context)
        return false unless FEEL.config.strict && @fn_name.to_s == "is defined" && @params&.size == 1
        return false unless function.equal?(Builtins.functions["is defined"])

        @params.first.eval(context)
        false
      rescue NameNotFound
        true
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

      # Calls `function` with these arguments, by the first of `signatures`
      # that fits the names given (see Parameters.call); null when none does,
      # and strict mode raises then.
      def call(function, signatures, context, function_name)
        values = @arguments.to_h { |argument| [argument.name, argument.value.eval(context)] }
        signatures ||= []
        if FEEL.config.strict && !Parameters.match(signatures, values)
          raise EvaluationError, "#{function_name} has no parameters named #{values.keys.join(", ")}"
        end
        Parameters.call(function, signatures, values)
      end
    end
  end
end
