# frozen_string_literal: true

# Saves execution states as the released 0.5.0 wrote them, for the tests
# that old saved states still load (legacy_state_test.rb). Run it with
# 0.5.0's own code and bundle, not this tree's:
#
#   git archive v0.5.0 | tar -x -C /tmp/v050
#   cd /tmp/v050/bpmn && BUNDLE_PATH=/tmp/v050-bundle bundle install
#   BUNDLE_PATH=/tmp/v050-bundle bundle exec ruby -Ilib -Itest \
#     path/to/generate_v0_5_0.rb path/to/fixtures/legacy/v0_5_0
#
# Each state has a .json file, and the files it was started from are
# named in index.json.
require "bpmn"
require "bigdecimal"
require "active_support/all"

out = ARGV.fetch(0)
fixtures = File.expand_path("test/fixtures/files", Dir.pwd)
read = ->(name) { File.read(File.join(fixtures, name)) }

# 0.5.0 ran the class a service task's type named.
Object.const_set(:ChooseFortuneService, Class.new do
  define_method(:call) { |_variables, _headers| "A foolish man listens to his heart. A wise man listens to cookies." }
end)

Time.zone = "America/New_York"
started = Time.zone.local(2026, 3, 7, 9, 30, 15)
Time.define_singleton_method(:now) { started.to_time }

# The values an app stored in variables in 0.5.0's day.
rich = {
  name:        "Eric",
  language:    "it",
  formal:      false,
  cookie:      true,
  nothing:     nil,
  count:       3,
  price:       BigDecimal("19.99"),
  ratio:       0.25,
  due_on:      Date.new(2026, 4, 1),
  due_at:      Time.zone.local(2026, 4, 1, 17, 0),
  stamped_at:  Time.utc(2026, 3, 7, 14, 30),
  reminded_at: DateTime.new(2026, 3, 8, 9, 0, 0, "+01:00"),
  wait:        2.hours,
  grace:       1.month,
  customer:    { id: 42, tags: %w[vip net-30], address: { city: "Rome" } },
  items:       [{ sku: "A1", qty: 2 }, { sku: "B2", qty: 1 }],
}

index = {}
save = lambda do |name, sources, execution, notes|
  File.write(File.join(out, "#{name}.json"), JSON.pretty_generate(JSON.parse(execution.serialize)))
  index[name] = { "sources" => sources, "notes" => notes }
end

hello = ["hello_world.bpmn", "choose_greeting.dmn"]
execution = BPMN.new(hello.map(&read)).start(variables: rich)
save.("hello_world_waiting", hello, execution, "At IntroduceYourself, with its PT2H boundary timer, and every kind of variable.")

execution.child_by_step_id("IntroduceYourself").signal(name: "Eric", language: "it", formal: false, cookie: true)
execution.run_automated_tasks
save.("hello_world_decided", hello, execution, "At GenerateMessage, after the decision and the service: choose_greeting is the decision's hash.")

{
  "message_waiting"        => "intermediate_catch_event_test.bpmn",
  "boundary_waiting"       => "boundary_event_test.bpmn",
  "event_based_waiting"    => "event_based_gateway_test.bpmn",
  "timer_waiting"          => "timer_event_definition_test.bpmn",
  "error_boundary_waiting" => "error_event_definition_test.bpmn",
  "parallel_waiting"       => "parallel_gateway_test.bpmn",
}.each do |name, file|
  execution = BPMN.new([read.(file)]).start(variables: { order_id: 7, placed_on: Date.new(2026, 3, 1) })
  save.(name, [file], execution, "Started from #{file} and left where it waits.")
rescue StandardError => e
  warn "#{name}: #{e.class}: #{e.message}"
end

execution = BPMN.new([read.("sub_process_test.bpmn")]).start(process_id: "EmbeddedSubProcessParent", variables: { order_id: 7 })
save.("sub_process_waiting", ["sub_process_test.bpmn"], execution, "Waiting inside an embedded subprocess.")

File.write(File.join(out, "index.json"), JSON.pretty_generate(index))
puts index.keys
