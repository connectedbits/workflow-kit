# frozen_string_literal: true

module FEEL
  class FEELTransform < Parslet::Transform
    # Names
    # Whitespace inside a name is collapsed, so `order  total` is `order total`.
    rule(name: simple(:n)) { n.to_s.strip.gsub(/\s+/, " ") }
    rule(backtick: simple(:b)) { b.to_s }

    # Literals
    rule(null: simple(:_)) { AST::NullLiteral.new }
    rule(boolean: simple(:b)) { AST::BooleanLiteral.new(b.to_s == "true") }
    rule(number: simple(:n)) { AST::NumericLiteral.new(n.to_s) }
    rule(string: simple(:s)) { AST::StringLiteral.new(FEELTransform.process_string(s.to_s)) }
    rule(string: sequence(:parts)) { AST::StringLiteral.new(FEELTransform.process_string(parts.map(&:to_s).join)) }

    rule(at_literal: simple(:inner)) {
      value = inner.is_a?(AST::StringLiteral) ? inner.value : inner.to_s
      AST::AtLiteral.new(value)
    }

    # Qualified name
    rule(qn_head: simple(:head), qn_tail: sequence(:tail)) {
      names = [head.to_s] + tail.map(&:to_s)
      AST::QualifiedName.new(names, names.join("."))
    }

    # Function invocation
    rule(fn_name: simple(:name_node), fn_params: subtree(:params), fn_property: sequence(:property)) {
      fn_name = name_node.is_a?(AST::QualifiedName) ? name_node.text : name_node.to_s
      param_list = params.nil? ? nil : FEELTransform.wrap(params)
      AST::FunctionInvocation.new(fn_name, param_list, property, nil, path: (name_node if name_node.is_a?(AST::QualifiedName)))
    }

    # Named arguments: `name: value`.
    rule(param_name: simple(:name), param_value: simple(:value)) { AST::NamedArgument.new(name.to_s, value) }
    rule(named_list: subtree(:arguments)) { AST::NamedArguments.new(FEELTransform.wrap(arguments)) }
    rule(fn_name: simple(:name_node), fn_named_params: simple(:named), fn_property: sequence(:property)) {
      fn_name = name_node.is_a?(AST::QualifiedName) ? name_node.text : name_node.to_s
      AST::FunctionInvocation.new(fn_name, nil, property, named, path: (name_node if name_node.is_a?(AST::QualifiedName)))
    }

    # Date/time literal
    rule(dt_keyword: simple(:kw), dt_head: simple(:head), dt_tail: sequence(:tail), dt_property: sequence(:property)) {
      AST::DateTimeLiteral.new(kw.to_s.gsub(/\s+/, " "), [head] + tail, property)
    }
    rule(dt_keyword: simple(:kw), dt_named_params: simple(:named), dt_property: sequence(:property)) {
      AST::DateTimeLiteral.new(kw.to_s.gsub(/\s+/, " "), nil, property, named)
    }

    # Path expression
    rule(filter: simple(:expression)) { AST::Filter.new(expression) }
    rule(call_params: subtree(:params)) { AST::Call.new(FEELTransform.wrap(params)) }
    rule(call_named: simple(:named)) { AST::Call.new(nil, named) }

    # Function definition
    rule(fparam_name: simple(:name)) { [name.to_s, nil] }
    rule(fparam_name: simple(:name), fparam_type: simple(:type)) { [name.to_s, type] }
    rule(fdef_params: subtree(:params), fdef_body: simple(:body)) {
      list = FEELTransform.wrap(params)
      list = [list] if list.first.is_a?(String)
      AST::FunctionDefinition.new(list.map(&:first), list.map(&:last), body)
    }
    rule(path_target: simple(:target), path_names: sequence(:steps)) {
      AST::PathExpression.new(target, steps.map { |step| step.is_a?(AST::Node) ? step : step.to_s })
    }

    # Arithmetic
    rule(negation: simple(:expr)) { AST::ArithmeticNegation.new(expr) }
    rule(exp_power: simple(:power)) { power }
    rule(exp_base: simple(:base), exp_tail: sequence(:powers)) do
      powers.reduce(base) { |result, power| AST::Exponentiation.new(result, power) }
    end

    rule(mul_op: simple(:op), mul_operand: simple(:operand)) { [op.to_s, operand] }
    rule(add_op: simple(:op), add_operand: simple(:operand)) { [op.to_s, operand] }

    rule(mul_head: simple(:head), mul_tail: subtree(:tail)) {
      AST::MultiplicativeOperation.new(head, Array(tail))
    }
    rule(add_head: simple(:head), add_tail: subtree(:tail)) {
      AST::AdditiveOperation.new(head, Array(tail))
    }

    rule(between_value: simple(:value), between_low: simple(:low), between_high: simple(:high)) {
      AST::Between.new(value, low, high)
    }

    # Comparison
    rule(cmp_left: simple(:left), cmp_op: simple(:op), cmp_right: simple(:right)) {
      AST::Comparison.new(left, op.to_s, right)
    }

    # Control flow
    rule(if_cond: simple(:cond), if_true: simple(:t), if_false: simple(:f)) {
      AST::IfExpression.new(cond, t, f)
    }

    # For expression
    rule(range_start: simple(:s), range_end: simple(:e)) { AST::IterationRange.new(s, e) }
    rule(iter_var: simple(:var), iter_list: simple(:list)) { [var.to_s, list] }

    rule(for_iterators: subtree(:iters), for_return: simple(:ret)) {
      iterators = iters.first.is_a?(Array) ? iters : [iters]
      AST::ForExpression.new(iterators, ret)
    }

    # Quantified expression
    rule(quantifier: simple(:q), quant_iterators: subtree(:iters), quant_expr: simple(:expr)) {
      iterators = iters.first.is_a?(Array) ? iters : [iters]
      AST::QuantifiedExpression.new(q.to_s, iterators, expr)
    }

    # In expression
    rule(in_left: simple(:left), in_test: simple(:test)) {
      AST::InExpression.new(left, [test])
    }
    rule(in_left: simple(:left), in_tests: simple(:test)) {
      AST::InExpression.new(left, [test])
    }
    rule(in_left: simple(:left), in_tests: subtree(:tests)) {
      AST::InExpression.new(left, FEELTransform.wrap(tests))
    }

    # Boolean
    rule(or_head: simple(:head), or_tail: sequence(:tail)) {
      tail.inject(head) { |acc, node| AST::Disjunction.new(acc, node) }
    }
    rule(and_head: simple(:head), and_tail: sequence(:tail)) {
      tail.inject(head) { |acc, node| AST::Conjunction.new(acc, node) }
    }

    # List
    rule(empty_list: simple(:_)) { AST::List.new([]) }
    rule(list_entries: subtree(:entries)) {
      AST::List.new(FEELTransform.wrap(entries))
    }

    # Context
    rule(empty_context: simple(:_)) { AST::Context.new([]) }
    rule(ctx_key: simple(:key), ctx_value: simple(:value)) { [key, value] }
    rule(context_entries: subtree(:entries)) {
      items = FEELTransform.wrap(entries)
      pairs = items.first.is_a?(Array) ? items : [items]
      AST::Context.new(pairs)
    }

    # Unary tests
    rule(ut_not_tests: subtree(:tests)) {
      AST::SimpleUnaryTests.new(FEELTransform.wrap(tests), negated: true)
    }
    rule(ut_tests: subtree(:tests)) {
      AST::SimpleUnaryTests.new(FEELTransform.wrap(tests))
    }
    rule(ut_dash: simple(:_)) { AST::SimpleUnaryTests.new(nil) }
    rule(ut_expression: simple(:expr)) { AST::ExpressionUnaryTest.new(expr) }
    rule(ut_op: simple(:op), ut_endpoint: simple(:endpoint)) {
      AST::SimplePositiveUnaryTest.new(op.to_s.strip, endpoint)
    }
    rule(ut_endpoint: simple(:endpoint)) {
      AST::SimplePositiveUnaryTest.new(nil, endpoint)
    }

    # Interval
    rule(iv_start: simple(:s), iv_first: simple(:first), iv_second: simple(:second), iv_end: simple(:e)) {
      AST::Interval.new(s.to_s, first, second, e.to_s)
    }

    # Instance of
    rule(type_name: simple(:n)) {
      AST::TypeExpression.named(n.is_a?(AST::QualifiedName) ? n.text : n.to_s.gsub(/\s+/, " "))
    }
    rule(type_kind: simple(:kind), type_param: simple(:param)) {
      AST::TypeExpression.public_send(kind.to_s, param)
    }
    rule(function_params: subtree(:params), function_return: simple(:return_type)) {
      AST::TypeExpression.function(FEELTransform.wrap(params), return_type)
    }
    rule(type_key: simple(:key), type_value: simple(:type)) { [key.to_s, type] }
    rule(type_entries: subtree(:entries)) {
      items = FEELTransform.wrap(entries)
      AST::TypeExpression.context(items.first.is_a?(Array) ? items : [items])
    }
    rule(iof_expr: simple(:expr), iof_type: simple(:type)) { AST::InstanceOf.new(expr, type) }

    # A subtree as a list: Parslet gives a lone item bare and none as nil.
    def self.wrap(value)
      case value
      when nil   then []
      when Array then value
      else            [value]
      end
    end

    def self.process_string(raw)
      result = +""
      i = 0
      while i < raw.length
        if raw[i] == "\\"
          i += 1
          case raw[i]
          when "n" then result << "\n"
          when "r" then result << "\r"
          when "t" then result << "\t"
          when '"' then result << '"'
          when "'" then result << "'"
          when "\\" then result << "\\"
          # Code points (DMN 1.5 grammar rule 64): \u and 4 hex digits, or
          # \U and 6. A UTF-16 surrogate pair, 🐎, is one
          # character.
          when "u", "U"
            digits = raw[i] == "u" ? 4 : 6
            hex = raw[(i + 1), digits]
            if hex&.match?(/\A\h{#{digits}}\z/)
              code = hex.to_i(16)
              i += digits
              low = raw[(i + 1), 6]
              if code.between?(0xD800, 0xDBFF) && low&.match?(/\A\\u[dD][c-fC-F]\h{2}\z/)
                code = 0x10000 + ((code - 0xD800) << 10) + (low[2, 4].to_i(16) - 0xDC00)
                i += 6
              end
              # Half a surrogate pair, or past Unicode, is no character: the
              # replacement character stands for it.
              code = 0xFFFD if code.between?(0xD800, 0xDFFF) || code > 0x10FFFF
              result << code.chr(Encoding::UTF_8)
            else
              result << raw[i]
            end
          # Any other escape is kept as written, as regular expressions need
          # (`split(s, "\s")`).
          else result << "\\" << raw[i].to_s
          end
        else
          result << raw[i]
        end
        i += 1
      end
      result
    end
  end
end
