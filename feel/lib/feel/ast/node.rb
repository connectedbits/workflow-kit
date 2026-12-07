# frozen_string_literal: true

module FEEL
  module AST
    # A name that isn't in scope, in strict mode.
    class NameNotFound < EvaluationError; end

    class Node
      def children
        []
      end

      # Whether this node, or any node under it, refers to the unary test input `?`.
      def references_input?
        children.any? { |child| child.is_a?(Node) && child.references_input? }
      end

      # Whether the name is read anywhere in this node or under it.
      def mentions?(name)
        instance_variables.any? { |variable| Node.mentions_in?(instance_variable_get(variable), name) }
      end

      def self.mentions_in?(value, name)
        case value
        when Node then value.mentions?(name)
        when Array then value.any? { |item| mentions_in?(item, name) }
        when Hash then value.any? { |key, item| mentions_in?(key, name) || mentions_in?(item, name) }
        else false
        end
      end

      def qualified_names_in_context(hash = {}, prefix = "", qualified_names = Set.new)
        hash.each do |key, value|
          new_prefix = prefix.empty? ? "#{key}" : "#{prefix}.#{key}"
          if value.is_a?(Hash)
            qualified_names_in_context(value, new_prefix, qualified_names)
          else
            qualified_names.add(new_prefix)
          end
        end if hash

        qualified_names.to_a
      end

      # A path (`e.a.b`), one property at a time.
      # Applies path steps: property names, and filters, which need the
      # context of the expression.
      def access_path(result, steps, context = {})
        steps.inject(result) do |value, step|
          step.is_a?(Node) ? step.apply(value, context) : access_property(value, step)
        end
      end

      def access_property(result, property_name)
        case result
        # DMN 1.5 Tables 65 and 66. A time's offset is a days and time
        # duration, null for a local time or one with a zone ID.
        when DateAndTime, Date, TimeOfDay
          case property_name
          when "year", "month", "day" then result.public_send(property_name) unless result.is_a?(TimeOfDay)
          when "weekday" then result.is_a?(Date) ? result.cwday : result.weekday unless result.is_a?(TimeOfDay)
          when "hour", "minute", "second" then result.public_send(property_name) unless result.is_a?(Date)
          when "time offset" then result.time_offset unless result.is_a?(Date)
          when "timezone" then result.zone unless result.is_a?(Date)
          end
        when FEEL::Range
          case property_name
          when "start" then result.start
          when "end" then result.end
          when "start included" then result.start_included
          when "end included" then result.end_included
          end
        # Only the parts of its own kind: duration("P1Y").days is null.
        when Duration
          result.parts[property_name.to_sym] if %w[years months days hours minutes seconds].include?(property_name)
        when Hash
          if result.key?(property_name.to_sym)
            result[property_name.to_sym]
          else
            result[property_name]
          end
        when Array
          # A path on a list of contexts maps over its items, so
          # `[{x: 1}, {x: 2}].x` is `[1, 2]` (DMN 1.5 section 10.3.2.5).
          result.map { |item| access_property(item, property_name) unless item.is_a?(Array) }
        end
      end

      def raise_evaluation_error(missing_name, ctx = {})
        names = qualified_names_in_context(ctx)
        checker = DidYouMean::SpellChecker.new(dictionary: names)
        guess = checker.correct(missing_name)
        suffix = " Did you mean #{guess.first}?" unless guess.empty?
        raise NameNotFound.new("Identifier #{missing_name} not found.#{suffix}")
      end
    end
  end
end
