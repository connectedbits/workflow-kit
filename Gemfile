source "https://rubygems.org"

gem "rake"

# ActiveSupport before 8.1 passes JSON.generate a quirks_mode option that json 3 rejects.
rails_version = ENV["RAILS_VERSION"]
gem "json", "< 3" if rails_version && !Gem::Requirement.new(rails_version).satisfied_by?(Gem::Version.new("8.1.0"))

gemspec path: "feel"
gemspec path: "dmn"
gemspec path: "bpmn"

# rubocop's AllCops/UseProjectIndex; rubydex needs Ruby 3.2+.
gem "rubydex", require: false if RUBY_VERSION >= "3.2"
