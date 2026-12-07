# frozen_string_literal: true

require "parslet"

module FEEL
  class Parser < Parslet::Parser
    # Whitespace
    rule(:space)  { match['\ \t\n\r'] }
    # Comments count as whitespace: Java-style `//` to end of line and `/* ... */`
    # (DMN 1.2+ spec, Section 10.3.1.2, "Additional syntax rules").
    rule(:line_comment)  { str("//") >> (match['\n\r'].absent? >> any).repeat }
    rule(:block_comment) { str("/*") >> (str("*/").absent? >> any).repeat >> str("*/") }
    rule(:spaces) { (space | line_comment | block_comment).repeat }

    # Character classes
    rule(:digit)  { match["0-9"] }
    rule(:digits) { digit.repeat(1) }

    rule(:name_start_unicode_char) {
      match["\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02FF\u0370-\u037D\u037F-\u1FFF\u200C-\u200D\u2070-\u218F\u2C00-\u2FEF\u3001-\uD7FF\uF900-\uFDCF\uFDF0-\uFFFD\u{10000}-\u{EFFFF}"]
    }
    rule(:name_part_unicode_char) {
      match["\u00B7\u0300-\u036F\u203F-\u2040"]
    }
    rule(:name_start_char) { str("?") | match["A-Za-z_"] | name_start_unicode_char }
    rule(:name_part_char)  { name_start_char | digit | name_part_unicode_char | str("'") }

    # Keywords that end a multi-word name (and can't start one), so that
    # `a and b`, `x in y` and `for i in xs return i` don't read as one name.
    KEYWORDS = %w[and or in instance return satisfies if then else for some every between].freeze

    rule(:keyword) {
      # The boundary check sits inside each alternative so `in` failing on
      # "instance" still lets `instance` be tried.
      KEYWORDS.map { |k| kw(k) }.reduce(:|)
    }

    # A keyword as a whole word, so `ifx` or `andy` isn't read as `if x` or `and y`.
    def kw(word)
      str(word) >> name_part_char.absent?
    end

    rule(:name_start) { name_start_char >> name_part_char.repeat }
    rule(:name_part)  { name_part_char.repeat(1) }

    # Function names that contain a keyword (`get or else`), matched whole
    # before the keyword rule can cut them short, but only when called, so a
    # function named `a or b` doesn't change what `a or b` means. Longest
    # first, so a name isn't cut short by another name that starts the same way.
    rule(:keyword_name) {
      names = words(@keyword_names)
      names ? names >> name_part_char.absent? >> (spaces >> str("(")).present? : str("").absent?
    }

    # Names in scope that the grammar would otherwise cut short, such as a
    # decision named `values in a list` or `decision A 2.1`, matched whole
    # wherever they appear (see Parser.whole_names). The spec reads a name
    # by what is in scope.
    rule(:scope_name) {
      names = words(@scope_names)
      names ? names >> name_part_char.absent? : str("").absent?
    }

    rule(:regular_name) {
      (keyword_name | scope_name |
       keyword.absent? >> name_start >> (space.repeat >> keyword.absent? >> name_part).repeat).as(:name)
    }

    # A context key may also use the spec's additional name symbols
    # (DMN 1.5 grammar rules 27 and 30), e.g. `{foo+bar: 1}`, where they
    # can't be read as operators.
    rule(:context_key_name) {
      (name_start >> (name_part_char | match["./\\-'+*’"] | space).repeat).as(:name) >> (spaces >> str(":")).present?
    }
    rule(:backtick_name) {
      str("`") >> (str("`").absent? >> any).repeat(1).as(:backtick) >> str("`")
    }
    rule(:name) { backtick_name | regular_name }

    # Tokens
    rule(:true_token)  { str("true") >> name_part_char.absent? }
    rule(:false_token) { str("false") >> name_part_char.absent? }
    rule(:null_token)  { str("null") >> name_part_char.absent? }
    rule(:date_time_keyword) {
      (str("date") >> space.repeat(1) >> str("and") >> space.repeat(1) >> str("time")) |
      str("time") | str("date") | str("duration")
    }
    rule(:reserved_word) {
      (true_token | false_token | null_token | date_time_keyword) >> name_part_char.absent?
    }

    # Literals
    rule(:boolean_literal) { (str("true") | str("false")).as(:boolean) >> name_part_char.absent? }
    rule(:null_literal)    { str("null").as(:null) >> name_part_char.absent? }
    rule(:numeric_literal) {
      # DMN 1.5 grammar rule 35: the integer part may be left out (`.5`), and
      # an exponent added (`1.2e3`).
      (str("-").maybe >> (digits >> (str(".") >> digits).maybe | str(".") >> digits) >>
       (match["eE"] >> match["+-"].maybe >> digits).maybe).as(:number)
    }

    rule(:double_string_character) {
      (str('"').absent? >> str("\\").absent? >> any) | (str("\\") >> any)
    }
    rule(:single_string_character) {
      (str("'").absent? >> str("\\").absent? >> any) | (str("\\") >> any)
    }
    rule(:string_literal) {
      (str('"') >> double_string_character.repeat.as(:string) >> str('"')) |
      (str("'") >> single_string_character.repeat.as(:string) >> str("'"))
    }

    rule(:at_literal) { str("@") >> string_literal.as(:at_literal) }

    rule(:date_time_literal) {
      date_time_keyword.as(:dt_keyword) >> spaces >>
      str("(") >> spaces >>
      (named_parameters.as(:dt_named_params) |
       expression.as(:dt_head) >> (spaces >> str(",") >> spaces >> expression).repeat.as(:dt_tail)) >>
      spaces >> str(")") >>
      path_step.repeat.as(:dt_property)
    }

    rule(:simple_literal) {
      numeric_literal | string_literal | boolean_literal | at_literal | date_time_literal
    }
    rule(:literal) { simple_literal | null_literal }

    # Function invocation
    rule(:function_invocation) {
      (reserved_word.absent? >> qualified_name).as(:fn_name) >> spaces >>
      str("(") >> spaces >>
      (named_parameters.as(:fn_named_params) | positional_parameters.maybe.as(:fn_params)) >>
      spaces >> str(")") >>
      path_step.repeat.as(:fn_property)
    }

    rule(:positional_parameters) {
      expression >> (spaces >> str(",") >> spaces >> expression).repeat
    }

    # `substring(string: "foobar", start position: 3)`
    rule(:named_parameter) {
      name.as(:param_name) >> spaces >> str(":") >> spaces >> expression.as(:param_value)
    }
    rule(:named_parameters) {
      (named_parameter >> (spaces >> str(",") >> spaces >> named_parameter).repeat).as(:named_list)
    }

    # Qualified name
    rule(:qualified_name) {
      name.as(:qn_head) >> (spaces >> str(".") >> spaces >> name).repeat.as(:qn_tail)
    }

    rule(:simple_value) {
      literal | function_invocation | qualified_name | interval
    }

    # Path expression (DMN 1.5 grammar rule 43): `.name` after an expression,
    # e.g. `{a: 1}.a` or `(x).a.b`. A name already reads its own dots
    # (`a.b.c`), and function invocations and date/time literals take theirs
    # directly, so this covers the rest. `..` is a range, not a path.
    rule(:path_step) { spaces >> str(".") >> str(".").absent? >> spaces >> name }
    # A filter or index, `l[item > 2]` or `l[1]` (DMN 1.5 grammar rule 50).
    rule(:filter_step) { str("[") >> spaces >> expression.as(:filter) >> spaces >> str("]") }
    # Invoking the value before it, `f(2)(3)` (DMN 1.5 grammar rule 38).
    rule(:call_step) {
      str("(") >> spaces >>
      (named_parameters.as(:call_named) | positional_parameters.maybe.as(:call_params)) >>
      spaces >> str(")")
    }
    rule(:postfix_step) { path_step | filter_step | call_step }

    # A function definition (DMN 1.5 grammar rules 55 and 56).
    rule(:function_definition) {
      str("function") >> spaces >> str("(") >> spaces >>
      (formal_parameter >> (spaces >> str(",") >> spaces >> formal_parameter).repeat).maybe.as(:fdef_params) >>
      spaces >> str(")") >> spaces >> expression.as(:fdef_body)
    }
    rule(:formal_parameter) {
      name.as(:fparam_name) >> (spaces >> str(":") >> spaces >> type.as(:fparam_type)).maybe
    }
    rule(:parenthesized_expression) { str("(") >> spaces >> expression >> spaces >> str(")") }
    rule(:path_target) { boxed_expression | parenthesized_expression | at_literal | simple_value }
    rule(:path_expression) {
      path_target.as(:path_target) >> postfix_step.repeat(1).as(:path_names)
    }

    # Arithmetic with precedence hierarchy
    # The common atoms come first and give way to a path expression only when
    # a `.name` follows them, which keeps them as fast to parse as before.
    rule(:arithmetic_atom) {
      instance_of |
      arithmetic_negation |
      str("(") >> spaces >> additive_expression >> spaces >> str(")") >> postfix_step.absent? |
      simple_value >> postfix_step.absent? |
      path_expression |
      # (if ...), (for ...), (some ...): not any expression, as `(< x)` after
      # `in` is a test.
      str("(") >> spaces >> (if_expression | for_expression | quantified_expression) >> spaces >> str(")")
    }

    # `instance of` binds tighter than negation (DMN 1.5 grammar rule 2.f is
    # above 2.e), so `-(1) instance of number` negates the instance of.
    rule(:arithmetic_negation) {
      (str("-") >> spaces >> instance_of.as(:negation)) |
      (str("-") >> spaces >> str("(") >> spaces >> expression.as(:negation) >> spaces >> str(")") >> postfix_step.absent?) |
      (str("-") >> spaces >> arithmetic_atom.as(:negation))
    }

    rule(:exponential_expression) {
      # Left-associative, "like all FEEL infix binary operators" (DMN 1.5, the
      # additional syntax rules after the grammar): `3 ** 4 ** 5` is
      # `(3 ** 4) ** 5`.
      (arithmetic_atom.as(:exp_base) >> (spaces >> str("**") >> spaces >> arithmetic_atom.as(:exp_power)).repeat(1).as(:exp_tail)) |
      arithmetic_atom
    }

    rule(:multiplicative_operation) {
      exponential_expression.as(:mul_head) >>
      (spaces >> (str("*") >> str("*").absent? | str("/")).as(:mul_op) >>
       spaces >> exponential_expression.as(:mul_operand)).repeat(1).as(:mul_tail)
    }

    rule(:multiplicative_expression) {
      multiplicative_operation | exponential_expression
    }

    rule(:additive_operation) {
      multiplicative_expression.as(:add_head) >>
      (spaces >> match['\\+\\-'].as(:add_op) >>
       spaces >> multiplicative_expression.as(:add_operand)).repeat(1).as(:add_tail)
    }

    rule(:additive_expression) {
      additive_operation | multiplicative_expression
    }

    rule(:arithmetic_expression) {
      additive_operation |
      multiplicative_operation |
      exponential_expression |
      arithmetic_negation |
      str("(") >> spaces >> arithmetic_expression >> spaces >> str(")")
    }

    # Comparison
    rule(:comparison_operator) {
      str("!=") | str("<=") | str(">=") | str("<") | str(">") | str("=")
    }

    rule(:comparison_operand) {
      arithmetic_expression |
      boxed_expression |
      str("(") >> spaces >> expression >> spaces >> str(")") |
      simple_value
    }

    rule(:comparison) {
      comparison_operand.as(:cmp_left) >> spaces >>
      comparison_operator.as(:cmp_op) >> spaces >>
      (if_expression | for_expression | quantified_expression | comparison_operand).as(:cmp_right)
    }

    # Control flow
    rule(:if_expression) {
      kw("if") >> spaces >>
      expression.as(:if_cond) >> spaces >>
      kw("then") >> spaces >>
      expression.as(:if_true) >> spaces >>
      kw("else") >> spaces >>
      expression.as(:if_false)
    }

    rule(:iteration_context) {
      (additive_expression.as(:range_start) >> spaces >> str("..") >> spaces >> additive_expression.as(:range_end)) |
      path_expression |
      boxed_expression |
      function_invocation |
      qualified_name
    }

    rule(:for_iterator) {
      name.as(:iter_var) >> spaces >> kw("in") >> spaces >> iteration_context.as(:iter_list)
    }

    rule(:for_expression) {
      kw("for") >> spaces >>
      (for_iterator >> (spaces >> str(",") >> spaces >> for_iterator).repeat).as(:for_iterators) >>
      spaces >> kw("return") >> spaces >>
      expression.as(:for_return)
    }

    rule(:quantified_expression) {
      (str("some") | str("every")).as(:quantifier) >> name_part_char.absent? >> spaces >>
      (for_iterator >> (spaces >> str(",") >> spaces >> for_iterator).repeat).as(:quant_iterators) >>
      spaces >> kw("satisfies") >> spaces >>
      expression.as(:quant_expr)
    }

    # In expression
    rule(:in_positive_unary_test) {
      interval |
      (unary_operator.as(:ut_op) >> spaces >> (additive_expression | boxed_expression).as(:ut_endpoint)) |
      boxed_expression.as(:ut_endpoint) >> postfix_step.absent? |
      (additive_expression.as(:ut_endpoint) >> (spaces >> comparison_operator).absent?)
    }

    rule(:in_positive_unary_tests) {
      in_positive_unary_test >>
      (spaces >> str(",") >> spaces >> in_positive_unary_test).repeat
    }

    rule(:in_expression) {
      (additive_expression | boxed_expression).as(:in_left) >> spaces >> kw("in") >> spaces >>
      (
        in_positive_unary_test.as(:in_test) |
        str("(") >> spaces >> in_positive_unary_tests.as(:in_tests) >> spaces >> str(")")
      )
    }

    # Boolean operators
    # DMN 1.5 grammar rule 49.b.
    rule(:between_expression) {
      comparison_operand.as(:between_value) >> spaces >> kw("between") >> spaces >>
      comparison_operand.as(:between_low) >> spaces >> kw("and") >> spaces >>
      comparison_operand.as(:between_high)
    }

    rule(:expression_no_bool) {
      in_expression | between_expression | comparison | arithmetic_expression | simple_value |
      str("(") >> spaces >> expression >> spaces >> str(")")
    }

    rule(:conjunction) {
      expression_no_bool.as(:and_head) >>
      (spaces >> kw("and") >> spaces >> expression_no_bool).repeat(1).as(:and_tail)
    }

    rule(:conjunction_or_expression_no_bool) {
      conjunction | expression_no_bool
    }

    rule(:disjunction) {
      conjunction_or_expression_no_bool.as(:or_head) >>
      (spaces >> kw("or") >> spaces >> conjunction_or_expression_no_bool).repeat(1).as(:or_tail)
    }

    # Instance of (DMN 1.5 grammar rules 51 and 52). It binds tighter than
    # arithmetic (rule 2.f is above 2.e), so its left side is a name, literal,
    # invocation or parenthesized expression, or a list or context as in
    # Table 61's `[123] instance of list<number>`.
    rule(:instance_of) {
      instance_of_operand.as(:iof_expr) >> spaces >> kw("instance") >> spaces >> kw("of") >> spaces >>
      type.as(:iof_type)
    }
    rule(:instance_of_operand) {
      path_expression | boxed_expression | simple_value | str("(") >> spaces >> expression >> spaces >> str(")")
    }

    # Built-in type names that contain the `and` keyword, which would end a name.
    MULTI_WORD_TYPE_NAMES = ["years and months duration", "days and time duration", "date and time"].freeze

    rule(:type) { parameterized_type | type_name.as(:type_name) }
    rule(:type_name) {
      multi_word = MULTI_WORD_TYPE_NAMES.map do |n|
        n.split.map { |word| str(word) }.reduce { |acc, word| acc >> space.repeat(1) >> word }
      end
      (multi_word.reduce(:|) >> name_part_char.absent?) | qualified_name
    }
    rule(:parameterized_type) {
      (str("function") >> spaces >> str("<") >> spaces >>
       (type >> (spaces >> str(",") >> spaces >> type).repeat).maybe.as(:function_params) >>
       spaces >> str(">") >> spaces >> str("->") >> spaces >> type.as(:function_return)) |
      ((str("list") | str("range")).as(:type_kind) >> spaces >> str("<") >> spaces >>
       type.as(:type_param) >> spaces >> str(">")) |
      (str("context") >> spaces >> str("<") >> spaces >> context_type_entries.as(:type_entries) >>
       spaces >> str(">"))
    }
    rule(:context_type_entries) {
      context_type_entry >> (spaces >> str(",") >> spaces >> context_type_entry).repeat
    }
    rule(:context_type_entry) {
      name.as(:type_key) >> spaces >> str(":") >> spaces >> type.as(:type_value)
    }

    # Boxed expressions
    rule(:list) {
      str("[]").as(:empty_list) |
      (str("[") >> spaces >> list_entries.as(:list_entries) >> spaces >> str("]"))
    }
    rule(:list_entries) {
      expression >> (spaces >> str(",") >> spaces >> expression).repeat
    }

    rule(:context) {
      str("{}").as(:empty_context) |
      (str("{") >> spaces >> context_entry_list.as(:context_entries) >> spaces >> str("}"))
    }
    rule(:context_entry_list) {
      context_entry >> (spaces >> str(",") >> spaces >> context_entry).repeat >> (str(",")).maybe
    }
    rule(:context_entry) {
      (null_literal | name >> (spaces >> str(":")).present? | context_key_name | string_literal).as(:ctx_key) >> spaces >> str(":") >> spaces >> expression.as(:ctx_value)
    }

    rule(:boxed_expression) { list | context }

    # Expression
    rule(:expression) {
      function_definition |
      for_expression |
      quantified_expression |
      if_expression |
      disjunction | conjunction |
      in_expression |
      between_expression |
      comparison |
      arithmetic_expression |
      boxed_expression |
      simple_value |
      operator_range |
      str("(") >> spaces >> expression >> spaces >> str(")")
    }

    # Unary test rules
    rule(:unary_operator) { str("<=") | str(">=") | str("!=") | str("<") | str(">") | str("=") }
    # A range from a comparison and one endpoint, `< 10` or `= 5`, as a value
    # (DMN 1.5 grammar rule 2.h).
    rule(:operator_range) { unary_operator.as(:ut_op) >> spaces >> endpoint.as(:ut_endpoint) }
    rule(:endpoint) { arithmetic_expression | simple_value }

    # An `instance of` is a boolean expression, so like a comparison it's
    # left to ut_expression, where a boolean result is the test.
    rule(:simple_positive_unary_test) {
      (((unary_operator.as(:ut_op) >> spaces) | (str("not").as(:ut_op) >> name_part_char.absent? >> spaces)).maybe >>
        instance_of.absent? >> endpoint.as(:ut_endpoint) >> (spaces >> comparison_operator).absent?) |
      interval
    }

    rule(:interval) {
      match['\\(\\]\\['].as(:iv_start) >> spaces >>
      endpoint.as(:iv_first) >> spaces >> str("..") >> spaces >>
      endpoint.as(:iv_second) >> spaces >>
      match['\\)\\[\\]'].as(:iv_end)
    }

    rule(:simple_positive_unary_tests) {
      simple_positive_unary_test >>
      (spaces >> str(",") >> spaces >> simple_positive_unary_test).repeat
    }

    # Each simple form must use up the whole input; otherwise (`? in [1, 2]`,
    # `odd(?) and ? > 1`) fall back to reading it as a full expression.
    rule(:end_of_input) { spaces >> any.absent? }

    rule(:simple_unary_tests) {
      (str("not") >> spaces >> str("(") >> spaces >>
       simple_positive_unary_tests.as(:ut_not_tests) >> spaces >> str(")") >> end_of_input) |
      (simple_positive_unary_tests.as(:ut_tests) >> end_of_input) |
      (str("-").as(:ut_dash) >> end_of_input) |
      expression.as(:ut_expression)
    }

    # Entry points
    rule(:start) { spaces >> expression >> spaces }
    rule(:start_unary) { spaces >> simple_unary_tests >> spaces }

    root(:start)

    # Matches any of the names, word by word with any whitespace between,
    # longest first so a name isn't cut short by another that starts the same
    # way; nil when there are none.
    def words(names)
      names.sort_by { |n| -n.length }.map do |n|
        n.split.map { |word| str(word) }.reduce { |acc, word| acc >> space.repeat(1) >> word }
      end.reduce(:|)
    end

    def initialize(keyword_names = [], scope_names = [])
      super()
      @keyword_names = keyword_names
      @scope_names = scope_names
    end

    # A parser that knows the current function names containing a keyword,
    # and the given names in scope that do. Configured functions can change
    # at any time, so one parser is cached per set of names.
    # A parser for each set of names to read whole, kept for reuse. The
    # sets come from names that appear in an expression's text (see
    # LiteralExpression#tree_for), so there are only so many.
    def self.parser(scope_names = [])
      names = keyword_names(FEEL.config.functions&.keys || []) | builtin_keyword_names
      scope_names = whole_names(scope_names).sort
      @parsers ||= {}
      @parsers[[names.sort, scope_names]] ||= new(names, scope_names)
    end

    def self.builtin_keyword_names
      @builtin_keyword_names ||= keyword_names(LiteralExpression.builtin_functions.keys)
    end

    # Characters a name may contain (DMN 1.5 grammar rule 30) that are also
    # operators or the path separator.
    NAME_SYMBOLS = %r{[./\-'+*’]}

    # The names in scope to match whole: those containing a keyword, or a
    # symbol that would otherwise end the name.
    def self.whole_names(names)
      names.map(&:to_s).select do |name|
        name.match?(NAME_SYMBOLS) || name.split.any? { |word| KEYWORDS.include?(word) }
      end
    end

    def self.keyword_names(names)
      names.map(&:to_s).select { |name| name.split.any? { |word| KEYWORDS.include?(word) } }
    end

    # `scope_names` are the names of the variables in scope; those containing
    # a keyword are read whole.
    #
    # Trees are kept, the most recently used FEEL.config.parse_cache_size of
    # them, shared by every thread: a tree doesn't change once built, and the
    # same text parsed by the same parser gives the same tree. Parsing is most
    # of what evaluating costs (about 1 ms against a few µs), and the same
    # expressions come back again and again. Text that doesn't parse is kept
    # too, so a broken expression in a loop fails as fast.
    def self.parse(expression, root: nil, scope_names: [])
      parser = self.parser(scope_names)
      atom = root == :simple_unary_tests ? parser.start_unary : parser.start
      max = FEEL.config.max_length
      raise SyntaxError, "The expression is #{expression.length} characters long, longer than FEEL.config.max_length (#{max})." if max && expression.to_s.length > max

      # A frozen copy: a key that holds the caller's string would change if
      # they changed it, and file the tree under the wrong text.
      text = expression.frozen? ? expression : expression.dup.freeze
      result = cached([atom.object_id, text]) do
        freeze_tree(FEELTransform.new.apply(atom.parse(expression)))
      rescue Parslet::ParseFailed
        failure(atom, expression)
      rescue SystemStackError
        SyntaxError.new("Invalid expression #{expression.to_s[0, 60].inspect}...: it nests too deeply to parse.")
      end
      raise SyntaxError.from(result) if result.is_a?(SyntaxError)

      result
    end

    CACHE = {}
    CACHE_LOCK = Mutex.new

    # The value kept for the key, or the block's, kept. A hit moves to the
    # end, and the first (least recently used) goes when the cache is full.
    def self.cached(key)
      size = FEEL.config.parse_cache_size
      return yield unless size.positive?

      CACHE_LOCK.synchronize do
        if CACHE.key?(key)
          value = CACHE.delete(key)
          return CACHE[key] = value
        end
      end
      value = yield # outside the lock: two threads may parse the same text, and agree
      CACHE_LOCK.synchronize do
        CACHE[key] = value
        CACHE.delete(CACHE.each_key.first) while CACHE.size > size
      end
      value
    end
    private_class_method :cached

    # Freezes a tree, its nodes and what they hold, so that one tree can
    # serve every evaluation and thread: a node that tried to keep something
    # while evaluating would raise FrozenError at once, rather than race.
    # Values that aren't the tree's own (a number, a date) are left as they
    # are.
    def self.freeze_tree(value)
      case value
      when AST::Node
        value.instance_variables.each { |name| freeze_tree(value.instance_variable_get(name)) }
      when Array
        value.each { |item| freeze_tree(item) }
      when Hash
        value.each { |key, item| freeze_tree(key) && freeze_tree(item) }
      when String
        nil
      else
        return value
      end
      value.freeze
    end
    private_class_method :freeze_tree

    def self.clear_cache
      CACHE_LOCK.synchronize { CACHE.clear }
    end

    # Where text the parser refused stops making sense, and why, as far as
    # can be told: the furthest point any rule reached, from parsing it
    # again (only after it failed, so a good parse pays nothing) with
    # Parslet's reporter of the deepest failure as well as its default one.
    def self.failure(atom, text)
      causes = [nil, DeepestFailure.new].flat_map do |reporter|
        atom.parse(text, **(reporter ? { reporter: reporter } : {}))
        []
      rescue Parslet::ParseFailed => e
        causes_in(e.parse_failure_cause)
      end
      position = causes.map { |cause| cause.pos.charpos }.max || 0
      expected = causes.select { |cause| cause.pos.charpos == position }.filter_map { |cause| cause.to_s[/\AExpected (".*?"), but got/, 1] }.uniq
      reason = if position >= text.length
        "unexpected end"
      elsif expected.size.between?(1, 3)
        "expected #{expected.join(" or ")}, got #{text[position, 12].inspect}"
      else
        "unexpected #{text[position, 12].inspect}"
      end
      line = text[0, position].count("\n") + 1
      column = position - (position.zero? ? -1 : text.rindex("\n", position - 1) || -1)
      SyntaxError.new("Invalid expression #{text.inspect}: #{reason} at line #{line}, column #{column}", line: line, column: column, position: position)
    end

    # The causes in a tree of them, each once. Parslet's causes share their
    # branches, so a walk down every path takes exponential time on text
    # like "(((1 + 2)".
    def self.causes_in(root)
      seen = {}.compare_by_identity
      queue = [root]
      while (cause = queue.pop)
        next if seen.key?(cause)

        seen[cause] = true
        queue.concat(cause.children)
      end
      seen.keys
    end
    private_class_method :causes_in

    # Parslet's reporter of the deepest failure, which at every failure
    # looks for the deepest cause below it, down every path of a tree whose
    # branches are shared: exponential time, as for causes_in. This one
    # remembers what it found below each cause.
    class DeepestFailure < Parslet::ErrorReporter::Deepest
      def initialize
        super
        @below = {}.compare_by_identity
      end

      private

      # The depth below the cause of its deepest descendant, and that
      # descendant (the first, of those as deep): what Deepest finds.
      def deepest_child(cause, rank = 0)
        depth, leaf = below(cause)
        [rank + depth, leaf]
      end

      def below(cause)
        @below[cause] ||= (cause.children || []).reduce([0, cause]) do |(depth, leaf), child|
          child_depth, child_leaf = below(child)
          child_depth + 1 > depth ? [child_depth + 1, child_leaf] : [depth, leaf]
        end
      end
    end
    private_constant :DeepestFailure

    def self.parse_test(expression, scope_names: [])
      parse(expression || "-", root: :simple_unary_tests, scope_names: scope_names)
    rescue SyntaxError => e
      raise SyntaxError.from(e, e.message.sub("Invalid expression", "Invalid unary test"))
    end
  end
end
