# frozen_string_literal: true

module FEEL
  class LiteralExpression
    class Invalid < FEEL::SyntaxError; end

    attr_reader :id, :text

    def self.from_json(json)
      LiteralExpression.new(id: json[:id], text: json[:text])
    end

    def initialize(id: nil, text:)
      @id = id
      @text = text&.strip
    end

    def to_s
      @text
    end

    def tree
      @tree ||= FEEL::Parser.parse(text)
    end

    # The tree for these variables: names in scope that contain a keyword,
    # like `values in a list`, are read whole, so it can differ from `tree`.
    def tree_for(variables)
      names = Parser.keyword_names(variables.to_h.keys)
      return tree if names.empty?

      @trees ||= {}
      @trees[names.sort] ||= parse(names)
    end

    # With variables, names in scope that contain a keyword are read whole.
    def valid?(variables = {})
      return false if blank?
      tree_for(variables).present?
    rescue SyntaxError
      false
    end

    def validate!
      raise Invalid, "Cannot parse: #{@text.inspect}" if blank?
      begin
        tree
      rescue SyntaxError => e
        raise Invalid, e.message
      end
    end

    def blank?
      text.blank?
    end

    def present?
      !blank?
    end

    # Numbers that aren't whole come out as Floats (see FEEL::Number).
    def evaluate(variables = {})
      raise Invalid, "Cannot parse: #{@text.inspect}" if blank?

      tree = begin
        tree_for(variables)
      rescue SyntaxError => e
        raise Invalid, e.message
      end
      Number.external(tree.eval(scope(variables)))
    end

    # Functions supplied from Ruby, configured or passed as variables, get
    # Integers and Floats rather than FEEL's BigDecimals.
    def functions
      builtins = LiteralExpression.builtin_functions
      custom = (FEEL.config.functions || {}).transform_values { |function| Number.external_function(function) }
      ActiveSupport::HashWithIndifferentAccess.new(builtins.merge(custom))
    end

    # The names an expression sees: the functions, then the variables. Ruby
    # procs and ranges become FEEL functions and ranges.
    def scope(variables)
      functions.merge(variables.to_h.transform_values { |value| internal(value) })
    end

    def internal(value)
      case value
      when Proc then Number.external_function(value)
      when ::Range then FEEL::Range.from_ruby(value)
      else value
      end
    end

    def parse(scope_names)
      FEEL::Parser.parse(text, scope_names: scope_names)
    end

    def named_functions
      return [] if text.blank?
      function_names = Set.new
      walk_tree = lambda do |node|
        if node.is_a?(AST::FunctionInvocation)
          function_names << node.fn_name
        end
        node.children.each { |child| walk_tree.call(child) }
      end
      walk_tree.call(tree)
      function_names.to_a
    end

    def named_variables
      return [] if text.blank?
      qualified_names = Set.new
      # `bound` holds names the expression defines itself (loop variables,
      # context keys), which aren't inputs.
      walk_tree = lambda do |node, bound|
        case node
        when AST::QualifiedName
          qualified_names << node.text unless bound.include?(node.names.first)
        when AST::ForExpression, AST::QuantifiedExpression
          scope = bound
          node.iterators.each do |var_name, list_expr|
            walk_tree.call(list_expr, scope)
            scope = scope + [var_name]
          end
          scope += ["partial"] if node.is_a?(AST::ForExpression)
          body = node.is_a?(AST::ForExpression) ? node.return_expr : node.expression
          walk_tree.call(body, scope)
        when AST::Context
          scope = bound
          node.entries.each do |key, value|
            walk_tree.call(value, scope)
            key = key.value if key.is_a?(AST::StringLiteral)
            scope = scope + [key] if key.is_a?(String)
          end
        else
          node.children.each { |child| walk_tree.call(child, bound) }
        end
      end
      walk_tree.call(tree, Set.new)
      qualified_names.to_a
    end

    # Built once: the functions keep no state. Each is marked as built in, so
    # its parameters are named by FEEL::Parameters::BUILTINS.
    def self.builtin_functions
      @builtin_functions ||= HashWithIndifferentAccess.new({
        # Conversion functions
        "string":           ->(from) {
          return if from.nil?
          from.is_a?(Numeric) && !from.is_a?(ActiveSupport::Duration) ? Number.to_text(from) : from.to_s
        },
        "number":           ->(from) {
          return if from.nil?
          from.include?(".") ? from.to_f : from.to_i
        },
        # Boolean functions
        "not":              ->(value) {
          if value == true || value == false
            !value
          end
        },
        "is defined":       ->(value) {
          return if value.nil?
          !value.nil?
        },
        "get or else":      ->(value, default) {
          value.nil? ? default : value
        },
        # String functions
        "substring":        ->(string, start, length) {
          return if string.nil? || start.nil?
          return "" if length.nil?
          string[start - 1, length]
        },
        "substring before": ->(string, match) {
          return if string.nil? || match.nil?
          string.split(match).first
        },
        "substring after":  ->(string, match) {
          return if string.nil? || match.nil?
          string.split(match).last
        },
        "string length":    ->(string) {
          return if string.nil?
          string.length
        },
        "upper case":       ->(string) {
          return if string.nil?
          string.upcase
        },
        "lower case":       -> (string) {
          return if string.nil?
          string.downcase
        },
        "contains":         ->(string, match) {
          return if string.nil? || match.nil?
          string.include?(match)
        },
        "starts with":      ->(string, match) {
          return if string.nil? || match.nil?
          string.start_with?(match)
        },
        "ends with":        ->(string, match) {
          return if string.nil? || match.nil?
          string.end_with?(match)
        },
        "matches":          ->(string, match) {
          return if string.nil? || match.nil?
          string.match?(match)
        },
        "replace":          ->(string, match, replacement) {
          return if string.nil? || match.nil? || replacement.nil?
          string.gsub(match, replacement)
        },
        "split":            ->(string, match) {
          return if string.nil? || match.nil?
          string.split(match)
        },
        "strip":            -> (string) {
          return if string.nil?
          string.strip
        },
        "extract":          -> (string, pattern) {
          return if string.nil? || pattern.nil?
          string.match(pattern).captures
        },
        # Numeric functions
        "decimal":          ->(n, scale) {
          return if n.nil? || scale.nil?
          n.round(scale)
        },
        "floor":            ->(n) {
          return if n.nil?
          n.floor
        },
        "ceiling":          ->(n) {
          return if n.nil?
          n.ceil
        },
        "round up":         ->(n) {
          return if n.nil?
          n.ceil
        },
        "round down":       ->(n) {
          return if n.nil?
          n.floor
        },
        "abs":              ->(n) {
          return if n.nil?
          n.abs
        },
        "modulo":           ->(n, divisor) {
          return if n.nil? || divisor.nil?
          n % divisor
        },
        "sqrt":             ->(n) {
          return if n.nil?
          Math.sqrt(n)
        },
        "log":              ->(n) {
          return if n.nil?
          Math.log(n)
        },
        "exp":              ->(n) {
          return if n.nil?
          Math.exp(n)
        },
        "odd":              ->(n) {
          return if n.nil?
          n.odd?
        },
        "even":             ->(n) {
          return if n.nil?
          n.even?
        },
        "random number":    ->(n) {
          return if n.nil?
          rand(n)
        },
        # List functions
        "list contains":    ->(list, match) {
          return if list.nil?
          return false if match.nil?
          list.include?(match)
        },
        "count":            ->(list) {
          return if list.nil?
          return 0 if list.empty?
          list.length
        },
        "min":              ->(list) {
          return if list.nil?
          list.min
        },
        "max":              ->(list) {
          return if list.nil?
          list.max
        },
        "sum":              ->(list) {
          return if list.nil?
          list.sum
        },
        "product":          ->(list) {
          return if list.nil?
          list.inject(:*)
        },
        "mean":             ->(list) {
          return if list.nil?
          Number.divide(list.sum, list.length)
        },
        "median":           ->(list) {
          return if list.nil?
          list.sort[list.length / 2]
        },
        "stddev":           ->(list) {
          return if list.nil?
          mean = list.sum / list.length.to_f
          Math.sqrt(list.map { |n| (n - mean)**2 }.sum / list.length)
        },
        "mode":             ->(list) {
          return if list.nil?
          list.group_by(&:itself).values.max_by(&:size).first
        },
        "all":              ->(list) {
          return if list.nil?
          list.all?
        },
        "any":              ->(list) {
          return if list.nil?
          list.any?
        },
        "sublist":          ->(list, start, length) {
          return if list.nil? || start.nil?
          return [] if length.nil?
          list[start - 1, length]
        },
        "append":           ->(list, item) {
          return if list.nil?
          list + [item]
        },
        "concatenate":      ->(list1, list2) {
          return [nil, nil] if list1.nil? && list2.nil?
          return [nil] + list2 if list1.nil?
          return list1 + [nil] if list2.nil?
          Array.wrap(list1) + Array.wrap(list2)
        },
        "insert before":    ->(list, position, item) {
          return if list.nil? || position.nil?
          list.insert(position - 1, item)
        },
        "remove":           ->(list, position) {
          return if list.nil? || position.nil?
          list.delete_at(position - 1); list
        },
        "reverse":          ->(list) {
          return if list.nil?
          list.reverse
        },
        "index of":         ->(list, match) {
          return if list.nil?
          return [] if match.nil?
          list.index(match) + 1
        },
        "union":            ->(list1, list2) {
          return if list1.nil? || list2.nil?
          list1 | list2
        },
        "distinct values":  ->(list) {
          return if list.nil?
          list.uniq
        },
        "duplicate values": ->(list) {
          return if list.nil?
          list.select { |e| list.count(e) > 1 }.uniq
        },
        "flatten":          ->(list) {
          return if list.nil?
          list.flatten
        },
        "sort":             ->(list) {
          return if list.nil?
          list.sort
        },
        "string join":      ->(list, separator) {
          return if list.nil?
          list.join(separator)
        },
        # Context functions
        "get value":        ->(context, name) {
          return if context.nil? || name.nil?
          context[name]
        },
        "context put":      ->(context, name, value) {
          return if context.nil? || name.nil?
          context[name] = value; context
        },
        "context merge":    ->(context1, context2) {
          return if context1.nil? || context2.nil?
          context1.merge(context2)
        },
        "get entries":      ->(context) {
          return if context.nil?
          context.entries
        },
        # Temporal functions
        "now":              ->() { Time.current.to_datetime },
        "today":            ->() { Date.today },
        "day of week":      ->(date) {
          return if date.nil?
          date.wday
        },
        "day of year":      ->(date) {
          return if date.nil?
          date.yday
        },
        "week of year":     ->(date) {
          return if date.nil?
          date.cweek
        },
        "month of year":    ->(date) {
          return if date.nil?
          date.month
        },
      }).each_value { |function| function.define_singleton_method(:feel_builtin?) { true } }.freeze
    end

    def as_json
      {
        id:   id,
        text: text,
      }
    end

  end
end
