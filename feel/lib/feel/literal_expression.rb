# frozen_string_literal: true

module FEEL
  class LiteralExpression
    class Invalid < FEEL::SyntaxError; end

    attr_reader :id, :text

    # With symbol or string keys.
    def self.from_json(json)
      LiteralExpression.new(id: json[:id] || json["id"], text: json[:text] || json["text"])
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

    # The tree for these variables: names in scope like `values in a list`
    # or `decision A 2.1` are read whole (see Parser.whole_names), so it can
    # differ from `tree`. Each set of such names needs its own parser, so
    # only those whose words all appear in the text count: the parsers and
    # trees are then bounded by the text, not by the variables' names.
    def tree_for(variables)
      names = Parser.whole_names(variables.to_h.keys).select { |name| name.split.all? { |word| text.to_s.include?(word) } }
      return tree if names.empty?

      @trees ||= {}
      @trees[names.sort] ||= parse(names)
    end

    # With variables, names in scope like `values in a list` are read whole.
    def valid?(variables = {})
      return false if blank?
      !tree_for(variables).nil?
    rescue SyntaxError
      false
    end

    def validate!
      raise Invalid, "Cannot parse: #{@text.inspect}" if blank?
      begin
        tree
      rescue SyntaxError => e
        raise Invalid.from(e)
      end
    end

    # Unicode spaces too, which `strip` leaves.
    def blank?
      text.nil? || text.match?(/\A[[:space:]]*\z/)
    end

    def present?
      !blank?
    end

    # Numbers that aren't whole come out as Floats (see FEEL::Number).
    def evaluate(variables = {})
      Value.to_ruby(evaluate_feel(variables))
    end

    # The value as FEEL holds it, not converted for Ruby: decimals as
    # BigDecimal, and dates, times and durations as FEEL's own values. For
    # passing values between expressions, as DMN does, without losing
    # precision on the way.
    def evaluate_feel(variables = {})
      raise Invalid, "Cannot parse: #{@text.inspect}" if blank?

      tree = begin
        tree_for(variables)
      rescue SyntaxError => e
        raise Invalid.from(e)
      end
      Limits.track { tree.eval(scope(variables)) }
    end

    # The built-in and configured functions. Functions supplied from Ruby,
    # configured or passed as variables, get Integers and Floats rather than
    # FEEL's BigDecimals. Built again only when the configured ones change.
    def functions
      LiteralExpression.functions(FEEL.config.functions || {})
    end

    # Kept with the configured functions' hash in one pair, so a thread never
    # sees one without the other.
    def self.functions(custom)
      key = custom.hash
      cached_key, table = @functions
      return table if cached_key == key

      custom = custom.to_h { |name, function| [name, Value.function_from_ruby(function, name.to_s)] }
      table = builtin_functions.merge(custom.transform_keys(&:to_s)).freeze
      @functions = [key, table]
      table
    end

    # The names an expression sees: the functions, then the variables. Ruby
    # procs, ranges and temporal values become FEEL ones.
    # Names are Strings in FEEL: a variable, or a context's entry, named by
    # a Symbol is named by its String (see Value.from_ruby).
    def scope(variables)
      Scope.new(Value.from_ruby(variables.to_h), functions)
    end

    def parse(scope_names)
      FEEL::Parser.parse(text, scope_names: scope_names)
    end

    # The functions the expression calls, each once.
    def called_functions
      return [] if blank?
      function_names = Set.new
      walk_tree = lambda do |node|
        function_names << node.fn_name if node.is_a?(AST::FunctionInvocation)
        # date(...), time(...), date and time(...) and duration(...) parse as literals.
        function_names << node.keyword if node.is_a?(AST::DateTimeLiteral)
        node.children.each { |child| walk_tree.call(child) }
      end
      walk_tree.call(tree)
      function_names.to_a
    end

    # The free variables: those the expression uses but doesn't define, so
    # they must come from its scope. Names it binds itself (loop variables,
    # context keys, a filter's `item`, a unary test's `?`) aren't listed.
    def free_variables
      return [] if blank?
      qualified_names = Set.new
      # `bound` holds names the expression defines itself (loop variables,
      # context keys), which aren't inputs; and from the start `?`, the
      # special variable a unary test binds to its implicit value (DMN 1.5
      # section 7.3.2).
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
        # `item` is the filter's own. A bare name in a filter may be an
        # entry of each item instead of a variable, which only the data can
        # tell: it is listed.
        when AST::Filter
          walk_tree.call(node.expression, bound + ["item"])
        when AST::FunctionDefinition
          walk_tree.call(node.body, bound + node.names)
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
      walk_tree.call(tree, Set["?"])
      qualified_names.to_a
    end

    # The built-in functions (see FEEL::Builtins), built once: they keep no
    # state.
    def self.builtin_functions
      @builtin_functions ||= Builtins.functions.transform_keys(&:to_s).freeze
    end

    def as_json
      {
        id:   id,
        text: text,
      }
    end

  end
end
