# frozen_string_literal: true

module DMN
  # Boxed expressions (DMN 1.5 sections 10.2 and 10.5): the decision logic
  # of a decision, a context entry, a function body and so on. Each is a
  # literal expression (FEEL text), a decision table, or one of the classes
  # here, which hold further expressions.
  #
  # An expression's JSON, like its XML, is a hash keyed by its kind:
  # `{ context: { context_entries: [...] } }`. `value` evaluates one in a
  # scope (a hash of names to values) and gives its value as FEEL holds it:
  # see FEEL::LiteralExpression#evaluate_feel. An expression's typeRef
  # converts its value to that type (see Types#coerce).
  module Expression
    module_function

    def kinds
      @kinds ||= {
        literal_expression:  LiteralExpression,
        decision_table:      DecisionTable,
        context:             Context,
        invocation:          Invocation,
        list:                List,
        relation:            Relation,
        function_definition: FunctionDefinition,
        conditional:         Conditional,
        filter:              Filter,
        for:                 For,
        some:                Some,
        every:               Every,
      }.freeze
    end

    # The expression in a hash that holds one under its kind, or nil. A kind
    # with a nil value, as from an empty `<context/>`, counts only if no
    # other kind has a value: as_json writes `literal_expression: nil` next
    # to a decision table.
    def from_json(json)
      return nil unless json.is_a?(Hash)

      present = kinds.keys.select { |kind| json.key?(kind) }
      key = present.find { |kind| !json[kind].nil? } || present.first or return nil
      expression = kinds[key].from_json(json[key] || {})
      expression.type_ref = json[key][:type_ref] if expression.respond_to?(:type_ref=) && json[key].is_a?(Hash)
      expression
    end

    def as_json(expression)
      return nil if expression.nil?

      json = expression.as_json
      json = json.merge(type_ref: expression.type_ref) if expression.respond_to?(:type_ref) && expression.type_ref && !json.key?(:type_ref)
      { kinds.key(expression.class) => json }
    end

    def value(expression, scope)
      result = case expression
      when nil then nil
      when FEEL::LiteralExpression then expression.evaluate_feel(scope)
      else expression.value(scope)
      end
      expression.respond_to?(:type_ref) ? coerce(result, expression.type_ref, scope) : result
    end

    # The value converted to a typeRef's type with the types in scope.
    def coerce(value, type_ref, scope)
      types = FEEL::AST::TypeExpression.types_in(scope)
      types && type_ref.present? ? types.coerce(value, type_ref) : value
    end

    # A copy of a scope to add names to, read by name as string or symbol.
    def scope(scope, names = {})
      ActiveSupport::HashWithIndifferentAccess.new(scope).merge!(names)
    end

    def boolean?(value)
      [true, false, nil].include?(value)
    end

    # An iterated value as a list, as FEEL converts a single value.
    def list(value)
      value.is_a?(Array) || value.nil? ? value : [value]
    end
  end

  # The typeRef of a boxed expression.
  module Typed
    attr_accessor :type_ref
  end

  # A boxed literal expression: FEEL text, with a typeRef.
  class LiteralExpression < FEEL::LiteralExpression
    include Typed

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(id: json[:id], text: json[:text]).tap { |expression| expression.type_ref = json[:type_ref] }
    end

    def as_json
      type_ref ? super.merge(type_ref: type_ref) : super
    end
  end

  # A boxed context (10.2.1.4): entries evaluated in order, each seeing
  # those before it. An entry without a name is the context's result.
  class Context
    include Typed

    Entry = Struct.new(:name, :type_ref, :expression)

    attr_reader :id, :entries

    def self.from_json(json)
      json = DMN.symbolize(json)
      entries = Array.wrap(json[:context_entries] || json[:context_entry]).map do |entry|
        entry ||= {}
        variable = entry[:variable] || {}
        Entry.new(variable[:name], variable[:type_ref], Expression.from_json(entry[:expression] || entry))
      end
      new(id: json[:id], entries: entries)
    end

    def initialize(id: nil, entries: [])
      @id = id
      @entries = entries
    end

    # The scope is shared by the entries as they are added, so a function
    # in one can call another, or itself.
    def value(scope)
      local = Expression.scope(scope)
      entries.each_with_object({}) do |entry, result|
        value = Expression.coerce(Expression.value(entry.expression, local), entry.type_ref, local)
        return value if entry.name.nil?

        local[entry.name] = value
        result[entry.name] = value
      end
    end

    def as_json
      {
        id:              id,
        context_entries: entries.map do |entry|
          { variable: { name: entry.name, type_ref: entry.type_ref }.compact.presence, expression: Expression.as_json(entry.expression) }.compact
        end,
      }
    end
  end

  # A boxed invocation (10.2.1.3): a function called with named arguments.
  # An argument that isn't bound is null.
  class Invocation
    include Typed

    Binding = Struct.new(:name, :expression)

    attr_reader :id, :function, :bindings

    def self.from_json(json)
      json = DMN.symbolize(json)
      bindings = Array.wrap(json[:bindings] || json[:binding]).map do |binding|
        binding ||= {}
        name = binding[:name] || binding.dig(:parameter, :name)
        Binding.new(name, Expression.from_json(binding[:expression] || binding))
      end
      new(id: json[:id], function: Expression.from_json(json[:function] || json), bindings: bindings)
    end

    def initialize(function:, bindings:, id: nil)
      @id = id
      @function = function
      @bindings = bindings
    end

    def value(scope)
      callee = Expression.value(function, scope)
      return nil unless callee.respond_to?(:call)

      arguments = bindings.to_h { |binding| [binding.name, Expression.value(binding.expression, scope)] }
      name = function.text.to_s.strip if function.is_a?(FEEL::LiteralExpression)
      # A function defined in FEEL or DMN, whose unbound parameters are null.
      if callee.respond_to?(:feel_signatures) && !callee.respond_to?(:feel_builtin?)
        names = callee.feel_signatures.first
        return nil unless (arguments.keys - names).empty?

        callee.call(*names.map { |parameter| arguments[parameter] })
      else
        args = FEEL::Parameters.bind(FEEL::Parameters.signatures(name, callee), arguments)
        args && callee.call(*args)
      end
    end

    def as_json
      {
        id:       id,
        function: Expression.as_json(function),
        bindings: bindings.map { |binding| { name: binding.name, expression: Expression.as_json(binding.expression) }.compact },
      }
    end
  end

  # A boxed list (10.2.1.5).
  class List
    include Typed

    attr_reader :id, :items

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(id: json[:id], items: Array.wrap(json[:items]).map { |item| Expression.from_json(item) })
    end

    def initialize(items:, id: nil)
      @id = id
      @items = items
    end

    def value(scope)
      items.map { |item| Expression.value(item, scope) }
    end

    def as_json
      { id: id, items: items.map { |item| Expression.as_json(item) } }
    end
  end

  # A relation (10.2.1.6): a list of contexts with the same keys, its
  # columns, one per row.
  class Relation
    include Typed

    attr_reader :id, :columns, :rows

    def self.from_json(json)
      json = DMN.symbolize(json)
      columns = Array.wrap(json[:columns] || json[:column]).map { |column| column.is_a?(Hash) ? column[:name] : column }
      rows = Array.wrap(json[:rows] || json[:row]).map do |row|
        Array.wrap(row.is_a?(Hash) ? row[:items] : row).map { |cell| Expression.from_json(cell) }
      end
      new(id: json[:id], columns: columns, rows: rows)
    end

    def initialize(columns:, rows:, id: nil)
      @id = id
      @columns = columns
      @rows = rows
    end

    def value(scope)
      rows.map do |row|
        columns.each_with_index.to_h { |column, index| [column, Expression.value(row[index], scope)] }
      end
    end

    def as_json
      { id: id, columns: columns, rows: rows.map { |row| row.map { |cell| Expression.as_json(cell) } } }
    end
  end

  # A boxed function definition (10.2.1.7): a function of its formal
  # parameters, a closure over the scope it's evaluated in. Only FEEL
  # functions are supported; a Java or PMML function is null.
  class FunctionDefinition
    include Typed

    Parameter = Struct.new(:name, :type_ref)

    # A function defined in DMN, callable from FEEL. Its arguments are
    # converted to its parameters' types, and if one can't be it isn't
    # called: its value is null. A business knowledge model's function type
    # (a function item definition) gives the type of its result.
    class Closure
      attr_reader :names

      def initialize(names, body, scope, type_refs: [], function_type_ref: nil)
        @names = names
        @body = body
        @scope = scope
        @type_refs = type_refs
        @function_type_ref = function_type_ref
      end

      def call(*args)
        return nil unless args.size == @names.size

        types = FEEL::AST::TypeExpression.types_in(@scope)
        if types
          coerced = @type_refs.zip(args).map { |type_ref, value| types.coerce(value, type_ref) }
          return nil if coerced.zip(args).any? { |converted, value| converted.nil? && !value.nil? }

          args = coerced
        end
        result = Expression.value(@body, Expression.scope(@scope, @names.zip(args).to_h))
        types ? types.coerce(result, types.function_output(@function_type_ref)) : result
      end

      def arity
        @names.size
      end

      def feel_signatures
        [@names]
      end

      def inspect
        "function(#{@names.join(', ')})"
      end
      alias to_s inspect
    end

    attr_reader :id, :kind, :parameters, :body

    def self.from_json(json)
      json = DMN.symbolize(json)
      parameters = Array.wrap(json[:parameters] || json[:formal_parameter]).map do |parameter|
        Parameter.new(parameter[:name], parameter[:type_ref])
      end
      new(id: json[:id], kind: json[:kind], parameters: parameters, body: Expression.from_json(json[:body] || json))
    end

    def initialize(parameters:, body:, id: nil, kind: nil)
      @id = id
      @kind = kind
      @parameters = parameters
      @body = body
    end

    # `function_type_ref` is a business knowledge model's type.
    def value(scope, function_type_ref: nil)
      return nil unless kind.blank? || kind == "FEEL"

      Closure.new(parameters.map(&:name), body, scope, type_refs: parameters.map(&:type_ref), function_type_ref: function_type_ref)
    end

    def as_json
      {
        id:         id,
        kind:       kind,
        parameters: parameters.map { |parameter| { name: parameter.name, type_ref: parameter.type_ref }.compact },
        body:       Expression.as_json(body),
      }.compact
    end
  end

  # A boxed conditional (10.2.1.8): `if`, `then` and `else` expressions. A
  # condition that isn't a boolean or null makes it null.
  class Conditional
    include Typed

    attr_reader :id, :condition, :then_expression, :else_expression

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(id: json[:id], condition: Expression.from_json(json[:if]),
          then_expression: Expression.from_json(json[:then]), else_expression: Expression.from_json(json[:else]))
    end

    def initialize(condition:, then_expression:, else_expression:, id: nil)
      @id = id
      @condition = condition
      @then_expression = then_expression
      @else_expression = else_expression
    end

    def value(scope)
      test = Expression.value(condition, scope)
      return nil unless Expression.boolean?(test)

      Expression.value(test == true ? then_expression : else_expression, scope)
    end

    def as_json
      { id: id, if: Expression.as_json(condition), then: Expression.as_json(then_expression), else: Expression.as_json(else_expression) }
    end
  end

  # A boxed filter (10.2.1.9): the items of a list for which the match
  # expression is true, with `item` the item and, for a context, its
  # entries in scope too, as in a FEEL filter. A match that isn't a boolean
  # or null, for any item, makes it null.
  class Filter
    include Typed

    attr_reader :id, :in_expression, :match

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(id: json[:id], in_expression: Expression.from_json(json[:in]), match: Expression.from_json(json[:match]))
    end

    def initialize(in_expression:, match:, id: nil)
      @id = id
      @in_expression = in_expression
      @match = match
    end

    def value(scope)
      list = Expression.list(Expression.value(in_expression, scope)) or return nil

      matches = list.map do |item|
        names = item.is_a?(Hash) ? item.merge("item" => item) : { "item" => item }
        Expression.value(match, Expression.scope(scope, names))
      end
      return nil unless matches.all? { |value| Expression.boolean?(value) }

      list.zip(matches).filter_map { |item, value| item if value == true }
    end

    def as_json
      { id: id, in: Expression.as_json(in_expression), match: Expression.as_json(match) }
    end
  end

  # The boxed iterators (10.2.1.10): `for` an iterator variable `in` a
  # list, `return` an expression for each item; or whether `some` or
  # `every` item `satisfies` one.
  class Iterator
    include Typed

    attr_reader :id, :variable, :in_expression, :body

    def self.from_json(json)
      json = DMN.symbolize(json)
      new(id: json[:id], variable: json[:iterator_variable] || json[:variable],
          in_expression: Expression.from_json(json[:in]), body: Expression.from_json(json[body_key]))
    end

    def initialize(variable:, in_expression:, body:, id: nil)
      @id = id
      @variable = variable
      @in_expression = in_expression
      @body = body
    end

    def as_json
      { id: id, variable: variable, in: Expression.as_json(in_expression), self.class.body_key => Expression.as_json(body) }
    end

    private

    def values(scope)
      list = Expression.list(Expression.value(in_expression, scope)) or return nil

      list.map { |item| Expression.value(body, Expression.scope(scope, variable => item)) }
    end
  end

  class For < Iterator
    def self.body_key = :return

    def value(scope)
      values(scope)
    end
  end

  # Three-valued, as FEEL's quantified expressions. A `satisfies` that isn't
  # a boolean or null, for any item, makes it null.
  class Some < Iterator
    def self.body_key = :satisfies

    def value(scope)
      results = values(scope) or return nil
      return nil unless results.all? { |value| Expression.boolean?(value) }
      return true if results.include?(true)

      results.all?(false) ? false : nil
    end
  end

  class Every < Iterator
    def self.body_key = :satisfies

    def value(scope)
      results = values(scope) or return nil
      return nil unless results.all? { |value| Expression.boolean?(value) }
      return false if results.include?(false)

      results.all?(true) ? true : nil
    end
  end
end
