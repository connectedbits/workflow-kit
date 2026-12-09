# frozen_string_literal: true

GEM_ROOT = File.join(File.dirname(__FILE__), "..")

# SimpleCov must start before the library is loaded, or it sees no files.
require "simplecov"
SimpleCov.start do
  enable_coverage :branch

  # simplecov 1.x renamed add_filter to skip, but Ruby < 3.2 can only install 0.22.
  SimpleCov.respond_to?(:skip) ? skip(%r{^/test/}) : add_filter(%r{^/test/})
end

require "minitest/autorun"
require "minitest/reporters"
require "minitest/spec"
require "minitest/focus"
require "pry"
require_relative "../lib/feel"
# The tests use ActiveSupport (travel_to, 1.day, TimeWithZone); the gem doesn't.
require "logger" # before ActiveSupport 7.0 and earlier, which need it loaded
require "active_support"
require "active_support/time"
require "active_support/testing/time_helpers"

Time.zone_default = Time.find_zone!("UTC")

Minitest::Reporters.use!(
  Minitest::Reporters::ProgressReporter.new(color: true),
    ENV,
    Minitest.backtrace_filter,
)


class Minitest::Spec
  include ActiveSupport::Testing::TimeHelpers

  # Runs the block with FEEL.config.ruby_values set to `kind`.
  def with_ruby_values(kind)
    previous = FEEL.config.ruby_values
    FEEL.config.ruby_values = kind
    yield
  ensure
    FEEL.config.ruby_values = previous
  end

  before :each do
  end

  after :each do
  end

  def file_fixture(filename)
    Pathname.new(File.join(GEM_ROOT, "/test/fixtures/files", filename))
  end

  def fixture_source(filename)
    file_fixture(filename).read
  end

  def eval(expression, context: {})
    FEEL::Parser.new.evaluate(expression, context: context)
  end

  def unary(context, expression)
    FEEL::Parser.new.unary_test(expression, context: context)
  end
end
