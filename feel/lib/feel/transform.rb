# frozen_string_literal: true

module FEEL
  module TreeBuilder
    def self.build(tree)
      case tree
      when Parslet::Slice
        tree.to_s
      when Array
        tree.map { |t| build(t) }
      when Hash
        build_node(tree)
      else
        tree
      end
    end

    def self.build_node(hash)
      keys = hash.keys

      if keys.include?(:null)
        AST::NullLiteral.new

      elsif keys.include?(:boolean)
        AST::BooleanLiteral.new(hash[:boolean].to_s == "true")

      elsif keys.include?(:number)
        AST::NumericLiteral.new(hash[:number].to_s)

      elsif keys.include?(:string)
        raw = hash[:string]
        str_content = raw.is_a?(Array) ? raw.map(&:to_s).join : raw.to_s
        AST::StringLiteral.new(process_string(str_content))

      elsif keys.include?(:at_literal)
        inner = build(hash[:at_literal])
        value = inner.is_a?(AST::StringLiteral) ? inner.value : inner.to_s
        AST::AtLiteral.new(value)

      elsif keys.include?(:fn_name)
        build_function_invocation(hash)

      elsif keys.include?(:dt_keyword)
        build_date_time_literal(hash)

      elsif keys.include?(:qn_head) && keys.include?(:qn_tail)
        build_qualified_name(hash)

      elsif keys.include?(:negation)
        AST::ArithmeticNegation.new(build(hash[:negation]))

      elsif keys.include?(:exp_base) && keys.include?(:exp_power)
        AST::Exponentiation.new(build(hash[:exp_base]), build(hash[:exp_power]))

      elsif keys.include?(:mul_head) && keys.include?(:mul_tail)
        build_multiplicative(hash)

      elsif keys.include?(:add_head) && keys.include?(:add_tail)
        build_additive(hash)

      elsif keys.include?(:cmp_left) && keys.include?(:cmp_op)
        AST::Comparison.new(build(hash[:cmp_left]), hash[:cmp_op].to_s, build(hash[:cmp_right]))

      elsif keys.include?(:if_cond)
        AST::IfExpression.new(build(hash[:if_cond]), build(hash[:if_true]), build(hash[:if_false]))

      elsif keys.include?(:or_head) && keys.include?(:or_tail)
        build_disjunction(hash)

      elsif keys.include?(:and_head) && keys.include?(:and_tail)
        build_conjunction(hash)

      elsif keys.include?(:empty_list)
        AST::List.new([])

      elsif keys.include?(:list_entries)
        entries = flatten_expressions(hash[:list_entries])
        AST::List.new(entries.map { |e| build(e) })

      elsif keys.include?(:empty_context)
        AST::Context.new([])

      elsif keys.include?(:context_entries)
        build_context(hash)

      elsif keys.include?(:ctx_key) && keys.include?(:ctx_value)
        { ctx_key: build(hash[:ctx_key]), ctx_value: build(hash[:ctx_value]) }

      elsif keys.include?(:ut_not_tests)
        tests = flatten_expressions(hash[:ut_not_tests]).map { |t| build(t) }
        AST::SimpleUnaryTests.new(tests, negated: true)

      elsif keys.include?(:ut_tests)
        tests = flatten_expressions(hash[:ut_tests]).map { |t| build(t) }
        AST::SimpleUnaryTests.new(tests)

      elsif keys.include?(:ut_dash)
        AST::SimpleUnaryTests.new(nil)

      elsif keys.include?(:ut_expression)
        AST::ExpressionUnaryTest.new(build(hash[:ut_expression]))

      elsif keys.include?(:ut_op)
        AST::SimplePositiveUnaryTest.new(hash[:ut_op].to_s.strip, build(hash[:ut_endpoint]))

      elsif keys.include?(:ut_endpoint) && !keys.include?(:ut_op)
        AST::SimplePositiveUnaryTest.new(nil, build(hash[:ut_endpoint]))

      elsif keys.include?(:iv_start)
        AST::Interval.new(
          hash[:iv_start].to_s, build(hash[:iv_first]),
          build(hash[:iv_second]), hash[:iv_end].to_s
        )

      elsif keys.include?(:iof_expr)
        type_node = build(hash[:iof_type])
        type_name = type_node.is_a?(AST::QualifiedName) ? type_node.text : type_node.to_s
        AST::InstanceOf.new(type_name)

      elsif keys.include?(:name)
        hash[:name].to_s.strip

      elsif keys.include?(:backtick)
        hash[:backtick].to_s

      else
        hash
      end
    end

    def self.build_qualified_name(hash)
      head = extract_name(hash[:qn_head])
      tail_raw = hash[:qn_tail]
      tail_names = case tail_raw
      when Array
        tail_raw.map { |t| extract_name(t) }
      else
        []
      end
      names = [head] + tail_names
      text = names.join(".")
      AST::QualifiedName.new(names, text)
    end

    def self.build_function_invocation(hash)
      name_node = build(hash[:fn_name])
      fn_name = name_node.is_a?(AST::QualifiedName) ? name_node.text : name_node.to_s

      params = if hash[:fn_params].nil?
        nil
      else
        flatten_expressions(hash[:fn_params]).map { |p| build(p) }
      end

      prop = extract_optional_property(hash[:fn_property])

      AST::FunctionInvocation.new(fn_name, params, prop)
    end

    def self.build_date_time_literal(hash)
      keyword = hash[:dt_keyword].to_s
      head = build(hash[:dt_head])

      tail_raw = hash[:dt_tail]
      tail_args = case tail_raw
      when Array then tail_raw.map { |t| build(t) }
      else []
      end
      args = [head] + tail_args

      prop = extract_optional_property(hash[:dt_property])

      AST::DateTimeLiteral.new(keyword, args, prop)
    end

    def self.build_multiplicative(hash)
      head = build(hash[:mul_head])
      ops = extract_op_tail(hash[:mul_tail], :mul_op)
      AST::MultiplicativeOperation.new(head, ops)
    end

    def self.build_additive(hash)
      head = build(hash[:add_head])
      ops = extract_op_tail(hash[:add_tail], :add_op)
      AST::AdditiveOperation.new(head, ops)
    end

    def self.build_disjunction(hash)
      head = build(hash[:or_head])
      tail_nodes = flatten_expressions(hash[:or_tail]).map { |t| build(t) }
      tail_nodes.inject(head) { |acc, node| AST::Disjunction.new(acc, node) }
    end

    def self.build_conjunction(hash)
      head = build(hash[:and_head])
      tail_nodes = flatten_expressions(hash[:and_tail]).map { |t| build(t) }
      tail_nodes.inject(head) { |acc, node| AST::Conjunction.new(acc, node) }
    end

    def self.build_context(hash)
      raw = hash[:context_entries]
      entries = flatten_expressions(raw)
      pairs = entries.filter_map do |entry|
        next unless entry.is_a?(Hash) && entry.key?(:ctx_key)
        [build(entry[:ctx_key]), build(entry[:ctx_value])]
      end
      AST::Context.new(pairs)
    end

    def self.extract_name(node)
      case node
      when Hash
        if node.key?(:name)
          node[:name].to_s.strip
        elsif node.key?(:backtick)
          node[:backtick].to_s
        elsif node.key?(:qn_head)
          extract_name(node[:qn_head])
        else
          build_node(node).to_s
        end
      when Parslet::Slice
        node.to_s.strip
      when String
        node.strip
      else
        node.to_s
      end
    end

    def self.extract_optional_property(prop_raw)
      case prop_raw
      when Array
        return nil if prop_raw.empty?
        extract_name(prop_raw.first)
      when Hash
        extract_name(prop_raw)
      when nil
        nil
      else
        prop_raw.to_s.strip.presence
      end
    end

    def self.extract_op_tail(tail, op_key)
      items = Array(tail)
      items.map do |item|
        next unless item.is_a?(Hash) && item.key?(op_key)
        op = item[op_key].to_s
        remaining = item.reject { |k, _| k == op_key }
        operand = build(remaining)
        [op, operand]
      end.compact
    end

    def self.flatten_expressions(tree)
      case tree
      when Array
        tree.flat_map { |t| flatten_expressions(t) }
      when Hash
        [tree]
      when Parslet::Slice
        [tree]
      when nil
        []
      else
        [tree]
      end
    end

    def self.process_string(raw)
      result = +""
      i = 0
      while i < raw.length
        if raw[i] == '\\'
          i += 1
          case raw[i]
          when 'n' then result << "\n"
          when 'r' then result << "\r"
          when 't' then result << "\t"
          when '"' then result << '"'
          when "'" then result << "'"
          when '\\' then result << '\\'
          else result << raw[i].to_s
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
