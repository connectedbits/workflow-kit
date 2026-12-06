# frozen_string_literal: true

module DMN
  # An item definition (DMN 1.5 section 7.3.3): a named type, built on a
  # FEEL type (`typeRef`), from components (a context type), or as a
  # function (`functionItem`), and a list of those if it's a collection.
  # Allowed values aren't checked: `instance of` ignores them, as the TCK
  # expects.
  class ItemDefinition
    attr_reader :id, :name, :type_ref, :is_collection, :item_components, :function_output_type_ref

    def self.from_json(json)
      json ||= {}
      function_item = json[:function_item]
      new(
        id: json[:id], name: json[:name], type_ref: json[:type_ref].presence,
        is_collection: json[:is_collection].to_s == "true",
        item_components: Array.wrap(json[:item_components] || json[:item_component]).map { |component| from_json(component) },
        function_output_type_ref: json[:function_output_type_ref] || (function_item[:output_type_ref] if function_item.is_a?(Hash)),
        function_item: json.key?(:function_item) || json.key?(:function_output_type_ref),
      )
    end

    def initialize(id: nil, name:, type_ref: nil, is_collection: false, item_components: [], function_item: false, function_output_type_ref: nil)
      @id = id
      @name = name
      @type_ref = type_ref
      @is_collection = is_collection
      @item_components = item_components
      @function_item = function_item || function_output_type_ref.present?
      @function_output_type_ref = function_output_type_ref
    end

    def function_item?
      @function_item
    end

    # As a FEEL type, its references to other item definitions resolved by
    # `types` when it's used.
    def type_expression(types)
      type = if item_components.any?
        FEEL::AST::TypeExpression.context(item_components.map { |component| [component.name, component.type_expression(types)] })
      elsif function_item?
        FEEL::AST::TypeExpression.function([], FEEL::AST::TypeExpression.named("Any"))
      else
        types.expression(type_ref) || FEEL::AST::TypeExpression.named("Any")
      end
      is_collection ? FEEL::AST::TypeExpression.list(type) : type
    end

    def as_json
      {
        id:                       id,
        name:                     name,
        type_ref:                 type_ref,
        is_collection:            is_collection || nil,
        item_components:          item_components.map(&:as_json).presence,
        function_item:            function_item? || nil,
        function_output_type_ref: function_output_type_ref,
      }.compact
    end
  end

  # A model's types, by name: FEEL's built-in types and the model's item
  # definitions. It resolves the item definitions named in FEEL types (see
  # FEEL::AST::TypeExpression), and goes in the scope under FEEL::TYPES.
  class Types
    def initialize(item_definitions)
      @definitions = item_definitions.to_h { |definition| [definition.name, definition] }
      @types = {}
      @expressions = {}
    end

    # The type of an item definition, or nil.
    def type(name)
      definition = @definitions[name] or return nil
      @types[name] ||= definition.type_expression(self)
    end

    # The FEEL type a typeRef names, or nil if it isn't one: an item
    # definition's name, whatever it contains, or a FEEL type. A namespace
    # prefix, as in `feel:string`, is dropped.
    def expression(type_ref)
      return nil if type_ref.blank?

      @expressions.fetch(type_ref) do
        @expressions[type_ref] = if @definitions.key?(type_ref)
          FEEL::AST::TypeExpression.named(type_ref)
        else
          FEEL::AST::TypeExpression.parse(type_ref.sub(/\A[A-Za-z_][\w.-]*:(?!:)/, ""))
        end
      end
    end

    # The value converted to the type a typeRef names (see
    # FEEL::AST::TypeExpression#coerce): null if it can't be.
    def coerce(value, type_ref)
      type = expression(type_ref) or return value
      type.coerce(value, self)
    end

    # The typeRef of a function item definition's result.
    def function_output(type_ref)
      definition = @definitions[type_ref.to_s]
      definition.function_output_type_ref if definition&.function_item?
    end

    def inspect
      "#<DMN::Types #{@definitions.keys.join(', ')}>"
    end
  end
end
