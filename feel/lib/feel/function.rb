# frozen_string_literal: true

module FEEL
  # A user-defined function, `function(a, b: number) a + b` (DMN 1.5 section
  # 10.3.2.13.2): a lexical closure over the scope it was defined in. Its
  # arguments are converted to its parameters' types (see
  # TypeExpression#coerce); calling it with one that can't be, or with the
  # wrong number of them, is null.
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

      args = coerce(args) or return nil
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

    # The arguments converted to the parameters' types, or nil if one can't be.
    def coerce(args)
      types = AST::TypeExpression.types_in(@scope)
      coerced = @types.zip(args).map { |type, value| type ? type.coerce(value, types) : value }
      coerced unless coerced.zip(args).any? { |converted, value| converted.nil? && !value.nil? }
    end
  end
end
