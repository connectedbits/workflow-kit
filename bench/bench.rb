# frozen_string_literal: true

# Times the paths adopters use most, for comparing before and after a change:
#
#   bundle exec ruby bench/bench.rb            # all
#   bundle exec ruby bench/bench.rb feel for   # those whose names include the words
#
# Each line is the time per call, the best of a few rounds.

require "bundler/setup"
require "benchmark"
require "feel"
require "dmn"
require "bpmn"

FIXTURES = File.expand_path("../bpmn/test/fixtures/files", __dir__)

def fixture(name) = File.read(File.join(FIXTURES, name))

def bench(name, calls)
  return unless ARGV.empty? || ARGV.all? { |word| name.include?(word) }

  yield # once to warm up, and to load what it loads
  best = 3.times.map { Benchmark.realtime { calls.times { yield } } }.min
  per = best / calls
  text = per >= 1e-3 ? format("%.2f ms", per * 1e3) : format("%.1f µs", per * 1e6)
  puts format("%-48s %12s", name, text)
end

VARIABLES = { "order" => { "total" => 120.5, "items" => [{ "price" => 10 }, { "price" => 20 }] }, "customer" => { "tier" => "gold" } }.freeze
EXPRESSION = 'if order.total > 100 and customer.tier = "gold" then order.total * 0.9 else order.total'

bench("feel evaluate (parse every call)", 2_000) { FEEL.evaluate(EXPRESSION, variables: VARIABLES) }
expression = FEEL::LiteralExpression.new(text: EXPRESSION)
bench("feel evaluate (reused expression)", 10_000) { expression.evaluate(VARIABLES) }
bench("feel test (parse every call)", 2_000) { FEEL.test(15, "[10..20], > 50", variables: {}) }
bench("feel sum of a list path", 2_000) { FEEL.evaluate("sum(order.items.price)", variables: VARIABLES) }
[100, 1_000, 5_000].each do |size|
  list = (1..size).to_a
  bench("feel for over #{size}", size > 1_000 ? 3 : 20) { FEEL.evaluate("for x in list return x * 2", variables: { "list" => list }) }
  bench("feel filter over #{size}", size > 1_000 ? 3 : 20) { FEEL.evaluate("list[item > 10]", variables: { "list" => list }) }
end
bench("feel string concat in for 1000", 5) { FEEL.evaluate('string join(for x in 1..1000 return string(x), ",")') }

dmn = fixture("dish.dmn")
definitions = DMN.definitions_from_xml(dmn)
decision_id = definitions.decisions.first.id
bench("dmn decide (parse the XML every call)", 200) { DMN.decide(decision_id, definitions_xml: dmn, variables: { season: "Winter", guest_count: 4 }) }
bench("dmn decide (parsed definitions)", 2_000) { definitions.evaluate(decision_id, variables: { season: "Winter", guest_count: 4 }) }

class BenchFortune
  def call(_variables, _headers) = "A fortune."
end
sources = [fixture("hello_world.bpmn"), fixture("choose_greeting.dmn")]
services = { "ChooseFortuneService" => BenchFortune }
bench("bpmn load the models", 200) { BPMN.new(sources, services: services) }
context = BPMN.new(sources, services: services)
bench("bpmn start and wait", 500) { context.start(variables: { name: "Eric", language: "it", formal: false, cookie: true }) }
state = context.start(variables: { name: "Eric", language: "it", formal: false, cookie: true }).serialize
bench("bpmn serialize", 2_000) { context.executions.last.serialize }
bench("bpmn restore", 2_000) { BPMN.new(sources, services: services).restore(state) }
bench("bpmn restore (shared context)", 2_000) { context.restore(state).tap { context.executions.pop } }
bench("bpmn restore, finish, save", 500) do
  execution = context.restore(state)
  execution.child_by_step_id("IntroduceYourself").signal(name: "Eric")
  execution.run_automated_tasks
  execution.serialize
  context.executions.pop
end
