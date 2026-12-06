# frozen_string_literal: true
require_relative "lib/dmn/version"

Gem::Specification.new do |spec|
  spec.name = "dmn"
  spec.version = DMN::VERSION
  spec.authors = ["Connected Bits"]
  spec.email = ["info@connectedbits.com"]

  spec.summary = "A light-weight DMN FEEL expression evaluator and business rule engine in Ruby."
  spec.description = "..."
  spec.homepage    = "https://www.connectedbits.com"
  spec.license = "MIT"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/connectedbits/workflow-kit/tree/main/dmn"

  spec.files = Dir["lib/**/*", "MIT-LICENSE", "Rakefile", "README.md"]

  spec.required_ruby_version = ">= 3.0"

  spec.add_dependency "feel", ">= 0.5.0"
  spec.add_dependency "activesupport", ">= 6.0"
  spec.add_dependency "ox", "~> 2.11"
end
