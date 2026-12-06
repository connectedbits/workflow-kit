# frozen_string_literal: true

module FEEL
  # The nodes the parser's tree becomes (see FEEL::Transform). Each
  # evaluates itself with eval(context).
  module AST
  end
end

require "feel/ast/node"
require "feel/ast/literals"
require "feel/ast/names"
require "feel/ast/arithmetic"
require "feel/ast/comparison"
require "feel/ast/iteration"
require "feel/ast/functions"
require "feel/ast/unary_tests"
require "feel/ast/types"
