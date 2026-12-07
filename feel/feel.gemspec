# frozen_string_literal: true
require_relative "lib/feel/version"

Gem::Specification.new do |spec|
  spec.name = "feel"
  spec.version = FEEL::VERSION
  spec.authors = ["Connected Bits"]
  spec.email = ["info@connectedbits.com"]

  spec.summary = "A light-weight FEEL expression evaluator in Ruby."
  spec.description = "FEEL (Friendly Enough Expression Language) from the DMN 1.5 spec, for Ruby. " \
                     "It evaluates expressions and unary tests against the variables and Ruby functions you give it. " \
                     "Evaluation has no side effects and is bounded, so expressions can be stored in a database " \
                     "or embedded in DMN, BPMN and form documents."
  spec.homepage    = "https://www.connectedbits.com"
  spec.license = "MIT"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/connectedbits/workflow-kit/tree/v#{spec.version}/feel"

  # CHANGELOG.md and UPGRADING.md are the repository's, copied in by `rake build` (see Rakefile).
  spec.files = Dir["lib/**/*", "docs/**/*.md", "MIT-LICENSE", "README.md", "CHANGELOG.md", "UPGRADING.md"]

  spec.required_ruby_version = ">= 3.0"

  spec.add_dependency "bigdecimal"
  spec.add_dependency "parslet", ">= 1.8"
  spec.add_dependency "tzinfo", "~> 2.0"
end
