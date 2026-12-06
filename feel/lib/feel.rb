# frozen_string_literal: true

require_relative "feel/version"

require "bigdecimal"
require "date"
require "json"
require "parslet"
require "time"
require "tzinfo"

module FEEL
  class SyntaxError < StandardError; end
  class EvaluationError < StandardError; end

  # The scope key for the types that names in type expressions refer to,
  # such as DMN item definitions (see AST::TypeExpression). A FEEL name
  # cannot contain the colon, so it is never a variable.
  TYPES = "feel:types"

  # The time now: ActiveSupport's Time.current, in the app's Time.zone, when
  # the app has it.
  def self.now
    ::Time.respond_to?(:current) ? ::Time.current : ::Time.now
  end
end

require "feel/configuration"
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
  def self.evaluate(expression_text, variables: {})
    literal_expression = FEEL::LiteralExpression.new(text: expression_text)
    raise SyntaxError, "Expression is not valid" unless literal_expression.valid?(variables)
    literal_expression.evaluate(variables)
  end

  def self.test(input, unary_tests_text, variables: {})
    unary_tests = FEEL::UnaryTests.new(text: unary_tests_text)
    raise SyntaxError, "Unary tests are not valid" unless unary_tests.valid?(variables)
    unary_tests.test(input, variables)
  end

  def self.config
    @config ||= Configuration.new
  end

  def self.configure
    yield(config)
  end
end
