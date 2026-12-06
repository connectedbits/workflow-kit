# frozen_string_literal: true

# BPMN with no ActiveSupport loaded (see ../../test/without_active_support.rb).
def check(actual, expected)
  raise "expected #{expected.inspect}, got #{actual.inspect}" unless actual == expected
end

# The hello world process's service (bpmn_test.rb has its own).
ChooseFortuneService = Class.new do
  define_method(:call) { |variables, _headers| "Fortune for #{variables["name"]}" }
end

files = File.expand_path("fixtures/files", __dir__)
sources = [File.read("#{files}/hello_world.bpmn"), File.read("#{files}/choose_greeting.dmn")]
execution = BPMN.new(sources, services: { "ChooseFortuneService" => ChooseFortuneService }).start
timer = execution.child_by_step_id("EggTimer")
check(timer.waiting?, true)
check(timer.timer_expires_at.is_a?(Time) && timer.timer_expires_at > Time.now, true)

state = JSON.parse(execution.serialize)
check(state["started_at"].match?(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(Z|[+-]\d\d:\d\d)\z/), true)
execution = BPMN.restore(sources, execution_state: execution.serialize, services: { "ChooseFortuneService" => ChooseFortuneService })
execution.child_by_step_id("IntroduceYourself").signal(name: "Eric", language: "it", formal: false, cookie: true)
execution.run_automated_tasks
execution.child_by_step_id("GenerateMessage").run
check(execution.completed?, true)
check(execution.variables["name"], "Eric")
check(execution.variables["message"].start_with?("👋 Ciao Eric"), true)

cron = BPMN::Cron.new("CRON_TZ=Europe/Berlin 0 0 9 * * MON-FRI")
check(cron.next_after(Time.utc(2024, 3, 29, 12)), Time.utc(2024, 4, 1, 7))
check(BPMN::Clock.add(BPMN.parse_time("2024-03-30T09:00:00[Europe/Berlin]"), "P1D"), Time.utc(2024, 3, 31, 7))
