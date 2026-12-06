# frozen_string_literal: true

module FEEL
  module AST
    # A type from `instance of` (DMN 1.5 grammar rule 52), a function's
    # parameter or a DMN typeRef. Conformance follows the type lattice (DMN
    # 1.5 Section 10.3.2.9): Null conforms to every type, every type conforms
    # to Any, and list, range and context types conform by their parameters.
    #
    # A name the lattice doesn't have, like a DMN item definition, is looked
    # up when the type is used, in `types`: an object whose `type(name)`
    # gives its TypeExpression, or nil. DMN puts it in the scope under
    # FEEL::TYPES. A type with a name neither knows isn't mapped.
    class TypeExpression
      # The built-in types, by name: a value is one when it is of that kind
      # (see FEEL::Kind). Null holds only null, which every type holds anyway.
      NAMED = {
        "Any"  => ->(_value) { true },
        "Null" => ->(_value) { false },
      }.merge(Kind::NAMES.transform_values { |kind| ->(value) { Kind.of(value) == kind } }).freeze

      # The type resolver in a scope, if any.
      def self.types_in(context)
        return nil unless context.respond_to?(:key?)

        context.key?(TYPES) ? context[TYPES] : context[TYPES.to_sym]
      end

      def self.named(name)
        check = NAMED[name]
        return new(name) { |value, _types| check.call(value) } if check

        new(name, reference: true) { |value, types| types.type(name).conforms?(value, types) }
      end

      def self.list(element_type)
        new("list<#{element_type.name}>", parts: [element_type]) do |value, types|
          value.is_a?(Array) && value.all? { |element| element_type.accepts?(element, types) }
        end
      end

      def self.range(point_type)
        new("range<#{point_type.name}>", parts: [point_type]) do |value, types|
          value.is_a?(FEEL::Range) && [value.start, value.end].compact.all? { |point| point_type.accepts?(point, types) }
        end
      end

      # Can't check a function's parameter or return types.
      def self.function(parameter_types, return_type)
        name = "function<#{parameter_types.map(&:name).join(', ')}>->#{return_type.name}"
        new(name) { |value, _types| value.respond_to?(:call) }
      end

      # A context conforms if it has every entry, of its type; it may have
      # others too.
      def self.context(entries)
        name = "context<#{entries.map { |key, entry_type| "#{key}: #{entry_type.name}" }.join(', ')}>"
        new(name, parts: entries.map(&:last)) do |value, types|
          value.is_a?(Hash) && entries.all? do |key, entry_type|
            stored_key = [key, key.to_sym].find { |k| value.key?(k) }
            stored_key && entry_type.accepts?(value[stored_key], types)
          end
        end
      end

      # A type from its FEEL syntax, `number` or `list<tName>`; nil if it
      # isn't one.
      def self.parse(text)
        tree = Parser.parse("null instance of #{text}")
        tree.type if tree.is_a?(InstanceOf)
      rescue SyntaxError
        nil
      end

      attr_reader :name

      def initialize(name, parts: [], reference: false, &check)
        @name = name
        @parts = parts
        @reference = reference
        @check = check
      end

      def mapped?(types = nil)
        return !types&.type(name).nil? if @reference

        @parts.all? { |part| part.mapped?(types) }
      end

      def null?
        name == "Null"
      end

      # Whether a non-null value's type conforms to this one.
      def conforms?(value, types = nil)
        @check.call(value, types)
      end

      # Like conforms?, but for a value inside a list, range or context,
      # where null (type Null) conforms to every type.
      def accepts?(value, types = nil)
        value.nil? || conforms?(value, types)
      end

      # The value converted to this type by DMN 1.5's implicit conversions
      # (Section 10.3.2.9.4), or null if it can't be: as it is if it
      # conforms, otherwise the item of a singleton list, a singleton list
      # of it, or a date as a date and time at UTC midnight. A type that
      # isn't mapped takes any value.
      def coerce(value, types = nil)
        return value if value.nil? || !mapped?(types)

        candidates = [value]
        candidates << value.first if value.is_a?(Array) && value.size == 1
        candidates << [value] unless value.is_a?(Array)
        candidates << DateAndTime.utc_midnight(value) if Kind.of(value) == :date
        candidates.compact.find { |candidate| conforms?(candidate, types) }
      end
    end
  end
end
