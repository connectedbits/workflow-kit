# frozen_string_literal: true

# Loads the gem with ActiveSupport made unloadable, then runs the checks
# file given: ruby test/without_active_support.rb GEM CHECKS. Each gem's
# without_active_support_test.rb runs it in its own process.
module Kernel
  alias_method :require_with_active_support, :require

  def require(name)
    raise LoadError, "loaded #{name} without ActiveSupport" if name.to_s.start_with?("active_support", "active_model")

    require_with_active_support(name)
  end
end

gem_name, checks = ARGV
$LOAD_PATH.unshift File.expand_path("../#{gem_name}/lib", __dir__)
require gem_name
abort "ActiveSupport is loaded" if defined?(ActiveSupport)
load checks
puts "ok"
