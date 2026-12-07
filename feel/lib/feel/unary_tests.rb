# frozen_string_literal: true

module FEEL
  class UnaryTests < LiteralExpression
    attr_reader :id, :text

    # With symbol or string keys.
    def self.from_json(json)
      UnaryTests.new(id: json[:id] || json["id"], text: json[:text] || json["text"])
    end

    def tree
      @tree ||= Parser.parse_test(text)
    end

    def parse(scope_names)
      Parser.parse_test(text, scope_names: scope_names)
    end

    def valid?(variables = {})
      return true if text.nil? || text == "-"
      !tree_for(variables).nil?
    rescue SyntaxError
      false
    end

    def test(input, variables = {})
      return true if text.nil? || text == "-"
      tree = tree_for(variables)
      Limits.track { tree.eval(scope(variables)).call(Value.from_ruby(input)) }
    end
  end
end
