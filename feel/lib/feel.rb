# frozen_string_literal: true

require_relative "feel/version"

require "bigdecimal"
require "date"
require "json"
require "parslet"
require "set" # loaded by itself only from Ruby 3.2
require "time"
require "tzinfo"

module FEEL
  # Text that isn't FEEL. Where it stops making sense, when known: the
  # 1-based `line` and `column`, and the 0-based `position` in the text.
  class SyntaxError < StandardError
    attr_reader :line, :column, :position

    def initialize(message = nil, line: nil, column: nil, position: nil)
      super(message)
      @line = line
      @column = column
      @position = position
    end

    # This class of error for another one, keeping where it is.
    def self.from(error, message = error.message)
      new(message, line: error.line, column: error.column, position: error.position)
    end
  end

  class EvaluationError < StandardError; end

  # The scope key for the types that names in type expressions refer to,
  # such as DMN item definitions (see AST::TypeExpression). A FEEL name
  # cannot contain the colon, so it is never a variable.
  TYPES = "feel:types"

  # The time now: FEEL.config.clock's, when one is set; otherwise
  # ActiveSupport's Time.current, in the app's Time.zone, when the app has
  # it, or Time.now. DMN and BPMN read it too.
  def self.now
    clock = config.clock
    return clock.call if clock

    ::Time.respond_to?(:current) ? ::Time.current : ::Time.now
  end
end

require "feel/configuration"
require "feel/scope"
require "feel/limits"
require "feel/number"
require "feel/value"
require "feel/temporal"
require "feel/range"
require "feel/kind"
require "feel/logic"
require "feel/function"
require "feel/parameters"
require "feel/ast"
require "feel/transform"
require "feel/parser"
require "feel/builtins"

require "feel/literal_expression"
require "feel/unary_tests"

module FEEL
  # Raises FEEL::SyntaxError, saying where, for text that isn't FEEL.
  # `functions` are Ruby functions by name for this call alone, beside
  # FEEL.config.functions, which every call shares: one tenant's, say.
  def self.evaluate(expression_text, variables: {}, functions: {})
    FEEL::LiteralExpression.new(text: expression_text).evaluate(with_functions(variables, functions))
  end

  def self.test(input, unary_tests_text, variables: {}, functions: {})
    FEEL::UnaryTests.new(text: unary_tests_text).test(input, with_functions(variables, functions))
  end

  # The variables, with the functions in scope beside them (and over a
  # variable of the same name).
  def self.with_functions(variables, functions)
    return variables if functions.nil? || functions.empty?

    variables.to_h.reject { |name, _| functions.key?(name.to_s) || functions.key?(name.to_s.to_sym) }.merge(functions.to_h { |name, function| [name.to_s, function] })
  end

  def self.config
    @config ||= Configuration.new
  end

  def self.configure
    yield(config)
  end
end
