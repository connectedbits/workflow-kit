# frozen_string_literal: true

# Saves execution states as bpmn 2.x writes them, for the tests that 1.x can
# take an instance back after a rollback from 2.x (rollback_test.rb).
#
# KEEP THESE CURRENT WITH THE LATEST 2.x. They were made by 2.0.0's code, on
# the cleanup branch before its release. Whenever 2.x changes what it saves
# (a new BPMN::Migrations::VERSION, a new field on an execution, a new
# TypedJSON tag), run this again with that 2.x and teach
# BPMN::Migrations.downgrade here what's new. Otherwise a rollback from that
# 2.x can fail on instances these tests say 1.x can take back.
#
# Run it with 2.x's own code and bundle, not this tree's. From a 2.x checkout:
#
#   bundle exec ruby -Ibpmn/lib \
#     path/to/1-x-stable/bpmn/test/fixtures/saved_by_2_x/generate.rb \
#     bpmn/test/fixtures/files path/to/1-x-stable/bpmn/test/fixtures/saved_by_2_x
#
# The first argument is 2.x's fixture models, the second where to write. Each
# state has a .json file; index.json names the models it was started from,
# copied alongside, and whether 1.x takes it back ("restores": true) or
# refuses it, as it can't run it as 2.x meant.
require "active_support/all" # as a Rails app has it, so its values are saved too
require "bpmn"
require "bigdecimal"
require "fileutils"

models = ARGV.fetch(0)
out = ARGV.fetch(1)
FileUtils.mkdir_p(out)

index = {}
sources_for = lambda do |files|
  files.map do |file|
    FileUtils.cp(File.join(models, file), File.join(out, file)) if File.exist?(File.join(models, file))
    File.read(File.join(out, file))
  end
end
save = lambda do |name, files, execution, restores, notes|
  File.write(File.join(out, "#{name}.json"), JSON.pretty_generate(JSON.parse(execution.serialize)))
  index[name] = { "sources" => files, "restores" => restores, "notes" => notes }
end
# Models written here give <incoming> and <outgoing>, which 1.x wires its
# flows from, as well as the flows' sourceRef and targetRef.
inline = lambda do |file, body, extra = ""|
  File.write(File.join(out, file), <<~XML)
    <?xml version="1.0" encoding="UTF-8"?>
    <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions_#{File.basename(file, ".bpmn")}" targetNamespace="http://bpmn.io/schema/bpmn">
      #{extra}
      <bpmn:process id="#{File.basename(file, ".bpmn").split("_").map(&:capitalize).join}" isExecutable="true">
        #{body}
      </bpmn:process>
    </bpmn:definitions>
  XML
  file
end

Time.zone = "America/New_York"

# Every kind of value an app, or FEEL, puts in variables.
feel = ->(expression) { FEEL.evaluate(expression) }
rich = {
  name:          "Eric",
  language:      "it",
  formal:        false,
  cookie:        true,
  nothing:       nil,
  count:         3,
  price:         BigDecimal("19.99"),
  ratio:         0.25,
  third:         Rational(1, 3),
  due_on:        Date.new(2026, 4, 1),
  due_at:        Time.zone.local(2026, 4, 1, 17, 0),
  stamped_at:    Time.utc(2026, 3, 7, 14, 30),
  reminded_at:   DateTime.new(2026, 3, 8, 9, 0, 0, "+01:00"),
  wait:          2.hours,
  grace:         1.month,
  feel_moment:   feel.("date and time(\"2026-03-07T09:30:00@Europe/Rome\")"),
  feel_offset:   feel.("date and time(\"2026-03-07T09:30:00+01:00\")"),
  feel_local:    feel.("date and time(\"2026-03-07T09:30:00\")"),
  feel_time:     feel.("time(\"09:30:00\")"),
  feel_days:     feel.("duration(\"P2DT3H\")"),
  feel_months:   feel.("duration(\"P1Y2M\")"),
  tagged:        { "$type" => "someone else's", "value" => 1 },
  customer:      { id: 42, tags: %w[vip net-30], address: { city: "Rome", since: Date.new(2020, 1, 2) } },
  items:         [{ sku: "A1", qty: 2, price: BigDecimal("5.5") }, { sku: "B2", qty: 1 }],
}
fortune = { "ChooseFortuneService" => ->(_variables, _headers) { "A foolish man listens to his heart. A wise man listens to cookies." } }

# What 1.x can run as 2.x would have: it takes these back.

hello = ["hello_world.bpmn", "choose_greeting.dmn"]
execution = BPMN.new(sources_for.(hello), services: fortune).start(variables: rich)
save.("hello_world_waiting", hello, execution, true, "At IntroduceYourself, with its PT2H boundary timer, and every kind of variable, typed.")

{
  "message_waiting"        => "intermediate_catch_event_test.bpmn",
  "boundary_waiting"       => "boundary_event_test.bpmn",
  "event_based_waiting"    => "event_based_gateway_test.bpmn",
  "timer_waiting"          => "timer_event_definition_test.bpmn",
  "error_boundary_waiting" => "error_event_definition_test.bpmn",
  "parallel_waiting"       => "parallel_gateway_test.bpmn",
}.each do |name, file|
  execution = BPMN.new(sources_for.([file])).start(variables: { order_id: 7, placed_on: Date.new(2026, 3, 1) })
  save.(name, [file], execution, true, "Started from #{file} and left where it waits.")
end

keyed = inline.("keyed_message.bpmn", <<~XML, '<bpmn:message id="Paid" name="Paid"><bpmn:extensionElements><zeebe:subscription correlationKey="=order_id" /></bpmn:extensionElements></bpmn:message>')
  <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
  <bpmn:intermediateCatchEvent id="WaitForPayment"><bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing><bpmn:messageEventDefinition messageRef="Paid" /></bpmn:intermediateCatchEvent>
  <bpmn:userTask id="Ship"><bpmn:incoming>f2</bpmn:incoming><bpmn:outgoing>f3</bpmn:outgoing></bpmn:userTask>
  <bpmn:endEvent id="End"><bpmn:incoming>f3</bpmn:incoming></bpmn:endEvent>
  <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="WaitForPayment" />
  <bpmn:sequenceFlow id="f2" sourceRef="WaitForPayment" targetRef="Ship" />
  <bpmn:sequenceFlow id="f3" sourceRef="Ship" targetRef="End" />
XML
execution = BPMN.new(sources_for.([keyed])).start(variables: { order_id: 7 })
save.("keyed_message_waiting", [keyed], execution, true, "Waiting for a message with correlation key 7, which 1.x doesn't check.")
execution.throw_message("Paid", correlation_key: "7")
save.("keyed_message_caught", [keyed], execution, true, "Past the keyed message, at Ship: the caught message's key is history.")

# What 1.x can't run as 2.x would: it refuses these, and leaves them as saved.

incident = inline.("gateway_incident.bpmn", <<~XML)
  <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
  <bpmn:exclusiveGateway id="Route"><bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>big</bpmn:outgoing></bpmn:exclusiveGateway>
  <bpmn:endEvent id="Big"><bpmn:incoming>big</bpmn:incoming></bpmn:endEvent>
  <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Route" />
  <bpmn:sequenceFlow id="big" sourceRef="Route" targetRef="Big"><bpmn:conditionExpression>=amount &gt; 100</bpmn:conditionExpression></bpmn:sequenceFlow>
XML
execution = BPMN.new(sources_for.([incident])).start(variables: { amount: 5 })
save.("incident_waiting", [incident], execution, false, "An exclusive gateway with no flow to take: an incident, which 1.x doesn't have.")

multi = inline.("multi_instance.bpmn", <<~XML)
  <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
  <bpmn:userTask id="Review">
    <bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing>
    <bpmn:multiInstanceLoopCharacteristics>
      <bpmn:extensionElements><zeebe:loopCharacteristics inputCollection="=reviewers" inputElement="reviewer" /></bpmn:extensionElements>
    </bpmn:multiInstanceLoopCharacteristics>
  </bpmn:userTask>
  <bpmn:endEvent id="End"><bpmn:incoming>f2</bpmn:incoming></bpmn:endEvent>
  <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Review" />
  <bpmn:sequenceFlow id="f2" sourceRef="Review" targetRef="End" />
XML
execution = BPMN.new(sources_for.([multi])).start(variables: { reviewers: %w[ann bob] })
save.("multi_instance_waiting", [multi], execution, false, "Halfway through a multi-instance task, which 1.x runs once.")

signal = inline.("signal_waiting.bpmn", <<~XML, '<bpmn:signal id="Go" name="Go" />')
  <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
  <bpmn:intermediateCatchEvent id="WaitForGo"><bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing><bpmn:signalEventDefinition signalRef="Go" /></bpmn:intermediateCatchEvent>
  <bpmn:endEvent id="End"><bpmn:incoming>f2</bpmn:incoming></bpmn:endEvent>
  <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="WaitForGo" />
  <bpmn:sequenceFlow id="f2" sourceRef="WaitForGo" targetRef="End" />
XML
execution = BPMN.new(sources_for.([signal])).start
save.("signal_waiting", [signal], execution, false, "Waiting for a signal, which 1.x doesn't have.")

cycle = inline.("timer_cycle.bpmn", <<~XML)
  <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
  <bpmn:userTask id="Work"><bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing></bpmn:userTask>
  <bpmn:boundaryEvent id="Nag" attachedToRef="Work" cancelActivity="false">
    <bpmn:outgoing>f3</bpmn:outgoing>
    <bpmn:timerEventDefinition><bpmn:timeCycle>R3/PT1H</bpmn:timeCycle></bpmn:timerEventDefinition>
  </bpmn:boundaryEvent>
  <bpmn:endEvent id="Nagged"><bpmn:incoming>f3</bpmn:incoming></bpmn:endEvent>
  <bpmn:endEvent id="End"><bpmn:incoming>f2</bpmn:incoming></bpmn:endEvent>
  <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Work" />
  <bpmn:sequenceFlow id="f2" sourceRef="Work" targetRef="End" />
  <bpmn:sequenceFlow id="f3" sourceRef="Nag" targetRef="Nagged" />
XML
execution = BPMN.new(sources_for.([cycle])).start
save.("timer_cycle_waiting", [cycle], execution, false, "A task with a repeating timer, which 1.x fires once.")

receive = inline.("receive_task.bpmn", <<~XML, '<bpmn:message id="Paid" name="Paid" />')
  <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
  <bpmn:receiveTask id="WaitForPayment" messageRef="Paid"><bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing></bpmn:receiveTask>
  <bpmn:endEvent id="End"><bpmn:incoming>f2</bpmn:incoming></bpmn:endEvent>
  <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="WaitForPayment" />
  <bpmn:sequenceFlow id="f2" sourceRef="WaitForPayment" targetRef="End" />
XML
execution = BPMN.new(sources_for.([receive])).start
save.("receive_task_waiting", [receive], execution, false, "At a receive task, which 1.x doesn't have.")

File.write(File.join(out, "index.json"), JSON.pretty_generate(index))
puts index.map { |name, entry| "#{entry["restores"] ? "restores" : "refused "} #{name}" }
