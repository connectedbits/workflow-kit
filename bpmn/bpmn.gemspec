# frozen_string_literal: true
require_relative "lib/bpmn/version"

Gem::Specification.new do |spec|
  spec.name        = "bpmn"
  spec.version     = BPMN::VERSION
  spec.authors     = ["Connected Bits"]
  spec.email       = ["info@connectedbits.com"]
  spec.homepage    = "https://www.connectedbits.com"
  spec.summary     = "A BPMN workflow engine in Ruby"
  spec.description = "BPMN is a workflow gem for Ruby applications based on the BPMN standard. It executes business processes and rules defined in a modeler."
  spec.license     = "MIT"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/connectedbits/workflow-kit/tree/v#{spec.version}/bpmn"

  # CHANGELOG.md and UPGRADING.md are the repository's, copied in by `rake build` (see Rakefile).
  spec.files = Dir["lib/**/*", "docs/**/*.md", "MIT-LICENSE", "README.md", "CHANGELOG.md", "UPGRADING.md"]

  spec.required_ruby_version = ">= 3.0"

  spec.add_dependency "dmn", "~> 2.0"
  spec.add_dependency "tzinfo", "~> 2.0"
end
