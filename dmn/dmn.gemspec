# frozen_string_literal: true
require_relative "lib/dmn/version"

Gem::Specification.new do |spec|
  spec.name = "dmn"
  spec.version = DMN::VERSION
  spec.authors = ["Connected Bits"]
  spec.email = ["info@connectedbits.com"]

  spec.summary = "A light-weight DMN FEEL expression evaluator and business rule engine in Ruby."
  spec.description = "Evaluates DMN (Decision Model and Notation) decisions in Ruby: decision tables with every " \
                     "hit policy, literal and boxed expressions, business knowledge models and decision services, " \
                     "read from the DMN XML a modeler such as Camunda's exports. " \
                     "Its expressions are FEEL, evaluated by the feel gem."
  spec.homepage    = "https://www.connectedbits.com"
  spec.license = "MIT"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/connectedbits/workflow-kit/tree/v#{spec.version}/dmn"

  # CHANGELOG.md and UPGRADING.md are the repository's, copied in by `rake build` (see Rakefile).
  spec.files = Dir["lib/**/*", "docs/**/*.md", "MIT-LICENSE", "README.md", "CHANGELOG.md", "UPGRADING.md"]

  spec.required_ruby_version = ">= 3.0"

  spec.add_dependency "feel", "~> 2.0"
  spec.add_dependency "ox", "~> 2.11"
end
