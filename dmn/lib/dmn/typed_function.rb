# frozen_string_literal: true

module DMN
  # A function defined in DMN, callable from FEEL: a boxed function
  # definition, a business knowledge model or a decision service. Its
  # arguments are converted to its parameters' types, and if one can't be
  # it isn't called: its value is null. Its function type (a function item
  # definition) gives the type of its result. Without types in scope it
  # takes its arguments as they are.
  class TypedFunction
    attr_reader :names

    def initialize(names, type_refs, output_type_ref, types)
      @names = names
      @type_refs = type_refs
      @output_type_ref = output_type_ref
      @types = types
    end

    def call(*args)
      return nil unless args.size == @names.size

      if @types
        coerced = @type_refs.zip(args).map { |type_ref, value| @types.coerce(value, type_ref) }
        return nil if coerced.zip(args).any? { |converted, value| converted.nil? && !value.nil? }

        args = coerced
      end
      result = evaluate(@names.zip(args).to_h)
      @types ? @types.coerce(result, @types.function_output(@output_type_ref)) : result
    end

    def arity
      @names.size
    end

    def feel_signatures
      [@names]
    end

    def inspect
      "#{label}(#{@names.join(', ')})"
    end
    alias to_s inspect

    private

    # The value for the arguments, by parameter name.
    def evaluate(arguments)
      raise NotImplementedError
    end

    def label
      "function"
    end
  end
end
