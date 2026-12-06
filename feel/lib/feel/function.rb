# frozen_string_literal: true

module FEEL
  # A user-defined function, `function(a, b: number) a + b` (DMN 1.5 section
  # 10.3.2.13.2): a lexical closure over the scope it was defined in. Calling
  # it with arguments that don't conform to its parameters' types, or with
  # the wrong number of them, is null.
  class Function
    attr_reader :names, :types

    # `types` holds a TypeExpression, or nil for an untyped parameter, per
    # name.
    def initialize(names, types, body, scope)
      @names = names
      @types = types
      @body = body
      @scope = scope
    end

    def call(*args)
      return nil unless args.size == @names.size
      return nil unless conforms?(args)

      scope = @scope.dup
      @names.zip(args) do |name, value|
        scope[name] = value
        scope[name.to_sym] = value
      end
      @body.eval(scope)
    end

    def arity
      @names.size
    end

    # The parameter names, for a call with named arguments.
    def feel_signatures
      [@names]
    end

    def inspect
      "function(#{@names.join(', ')})"
    end
    alias to_s inspect

    private

    def conforms?(args)
      @types.zip(args).all? do |type, value|
        type.nil? || !type.mapped? || value.nil? || type.conforms?(value)
      end
    end
  end
end
