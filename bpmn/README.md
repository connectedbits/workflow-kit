# BPMN

A workflow engine for Ruby applications based on the [BPMN](https://www.bpmn.org) standard. It executes business processes defined in a [modeler](https://camunda.com/download/modeler/). It uses [DMN](https://github.com/connectedbits/workflow-kit/tree/main/dmn) to evaluate business rules and [FEEL](https://github.com/connectedbits/workflow-kit/tree/main/feel) to evaluate expressions in the BPMN model.

It reads models as Camunda 8 (Zeebe) runs them: its `zeebe:` extensions
and FEEL expressions. Camunda 7's `camunda:` extensions and `${...}`
expressions aren't read.

## Usage

The engine executes business processes like [this one](/test/fixtures/files/hello_world.bpmn).

![Example](test/fixtures/files/hello_world.png)

Processes are made of a series of tasks. Tasks can be manual (require `signal` to be called) or automated (can be `run` by the engine). The engine supports the following task types:

- Task and UserTask (manual): requires a signal to continue.
- ServiceTask (automated): calls the service registered for its task definition's type (see [Service tasks](#service-tasks)); without one it waits for a signal.
- BusinessRuleTask (automated): evaluates its `zeebe:calledDecision`, from a DMN source given with the BPMN; with a `zeebe:taskDefinition` instead, it's a job, like a service task.
- ScriptTask (automated): evaluates its `zeebe:script` FEEL expression.
- SendTask (automated), like a service task; ReceiveTask, which waits for its message; ManualTask, which completes at once.

To start the process, initialize with the BPMN and DMN source files, then call `start`.

```ruby
sources = [
  File.read("hello_world.bpmn"),
  File.read("choose_greeting.dmn")
]
# The ChooseFortune service task's type is ChooseFortuneService.
services = { "ChooseFortuneService" => ->(variables, headers) { "A closed mouth gathers no feet." } }
execution = BPMN.new(sources, services:).start
```

### Service tasks

A service task's `zeebe:taskDefinition type` names a service, which you
register by that type: in `BPMN.config.services` for every context, or
`BPMN.new(sources, services:)` and `BPMN.restore(sources, execution_state:,
services:)` for one. A service is a callable, or a class whose instances
are, called as `call(variables, headers)` with the variables the task sees
and its `zeebe:taskHeaders`. What it returns completes the task: a Hash is
merged into the variables, anything else (`false`, `{}`, `""` too) is stored
under the task's id in snake case. Only `nil` leaves the task waiting, for your code to `signal` it
later, as when the work is done in a background job.

A service gets its own copy of the variables and headers: changing them
changes nothing in the process. A job type written as an expression
(`=channel + "-send"`) is evaluated when the task runs, and a business rule
task with a `zeebe:taskDefinition` is a job too.

A service that raises is tried again at once, up to its task's `retries`
(3 by default, as in Zeebe). Then the task gets an incident, naming the
exception, and waits; `run_automated_tasks` passes it over, and the other
tasks run. `resolve_incident` tries it again:

```ruby
execution.incidents.each(&:resolve_incident) # once the mail server is back
```

A script or decision that raises gets an incident at once.

To throw a BPMN error, as a Zeebe job worker does, a service raises
`BPMN::ServiceError` with the error's code, and optionally a message and
variables:

```ruby
raise BPMN::ServiceError.new("card-declined", "Insufficient funds", variables: { reason: "funds" })
```

It isn't retried. The error goes to the nearest catcher around the task,
by its `errorCode` (see [Error Event
Definition](docs/event_definitions.md#error-event-definition)), which ends
the task; the variables go to the catch event, for its output mappings.
An error nothing catches gets the task an incident, with its code and
message, and `resolve_incident` runs the service again.

A type with no service registered waits, as a `nil` result does: as in Zeebe, it's a
job for a worker outside the engine. The type is never a Ruby class name,
so a model, even one a user edited, can't choose which code runs.

It's often useful to print the process state to the console.

```ruby
execution.print
```

```ruby
HelloWorld "Hello World" started * Flow_080794y

0 StartEvent Start: completed * out: Flow_080794y
1 UserTask IntroduceYourself "Introduce Yourself": waiting * in: Flow_080794y
2 BoundaryEvent EggTimer "After 2 hours - Times Up!": waiting
```

The HelloWorld process began at the Start event and is _waiting_ at the IntroduceYourself user task. This is an important concept in the BPMN engine. A process might be waiting for a user to complete a form, or a background job to complete. It's common to save the state of the process until a task is complete, a row per instance in your database. Calling `serialize` on a process returns the execution state so it can be continued later. When two things can happen to one instance at once (a form submitted while a timer job runs), it's your code's job to let one at a time restore, act and save, with a row lock say: see [Execution](docs/execution.md#threads-and-locking).

```ruby
# Returns the process state as JSON text.
execution_state = execution.serialize

# Now we can save the execution state in a database until a user submits a form (UserTask)
# or a background job completes (ServiceTask)

# Restores the process from the execution state: the text, or it parsed (as a
# JSON column gives it back). The state given is left as it was.
# The services aren't in the state: give them again (or set BPMN.config.services).
execution = BPMN.restore(sources, execution_state:, services:)

# Now we can continue the process by `signaling` the waiting task.
step = execution.child_by_step_id("IntroduceYourself")
step.signal(name: "Eric", language: "it", formal: false, cookie: true)
```

Variables come back from a saved state as the types they went in as: a
`Date`, `Time` (in its zone), `DateTime`, `BigDecimal`, `Rational`, FEEL's
own date and times and durations, and with ActiveSupport a `TimeWithZone`
or `ActiveSupport::Duration`. The state tags each, as
`{"$type": "date", "value": "2030-01-02"}`. Names are Strings. Anything
else is written as its JSON: a Symbol is a String, and an object of your
own is its `as_json` or `to_s`.

After the IntroduceYourself task is _signaled_, the execution continues.

```ruby
HelloWorld "Hello World" started * Flow_0gi9kt6, Flow_0pb7kh6

{
  "name": "Eric",
  "language": "it",
  "formal": false,
  "cookie": true
}

0 StartEvent Start: completed * out: Flow_080794y
1 UserTask IntroduceYourself "Introduce Yourself": completed { "name": "Eric", "language": "it", "formal": false, "cookie": true } * in: Flow_080794y * out: Flow_0t9jhga
2 BoundaryEvent EggTimer "After 2 hours - Times Up!": terminated
3 ParallelGateway Split: completed * in: Flow_0t9jhga * out: Flow_0gi9kt6, Flow_0q1vtg3
4 BusinessRuleTask ChooseGreeting "Choose Greeting": waiting * in: Flow_0gi9kt6
5 ExclusiveGateway WantsCookie "User wants cookie?": completed * in: Flow_0q1vtg3 * out: Flow_0pb7kh6
6 ServiceTask ChooseFortune "Choose Fortune": waiting * in: Flow_0pb7kh6
```

When execution reaches the Split parallel gateway, it forks into two paths. The first path is _waiting_ at the ChooseGreeting business rule task. The second reaches the WantsCookie exclusive gateway and _evaluates_ the sequence flow conditions before continuing to the ChooseFortune service task. Automated tasks can be `run` individually by the engine or `run_automated_tasks` to run all _waiting_ tasks.

```ruby
execution.run_automated_tasks
```

Now, both paths are joined into one and execution is _waiting_ at the script task. Notice, the results of previous tasks are merged into the process variables.

```ruby
HelloWorld "Hello World" started * Flow_0ws7a4m

{
  "name": "Eric",
  "language": "it",
  "formal": false,
  "cookie": true,
  "choose_greeting": "Ciao",
  "choose_fortune": "A foolish man listens to his heart. A wise man listens to cookies."
}

0 StartEvent Start: completed * out: Flow_080794y
1 UserTask IntroduceYourself "Introduce Yourself": completed { "name": "Eric", "language": "it", "formal": false, "cookie": true } * in: Flow_080794y * out: Flow_0t9jhga
2 BoundaryEvent EggTimer "After 2 hours - Times Up!": terminated
3 ParallelGateway Split: completed * in: Flow_0t9jhga * out: Flow_0gi9kt6, Flow_0q1vtg3
4 BusinessRuleTask ChooseGreeting "Choose Greeting": completed { "choose_greeting": "Ciao" } * in: Flow_0gi9kt6 * out: Flow_1652shv
5 ExclusiveGateway WantsCookie "User wants cookie?": completed * in: Flow_0q1vtg3 * out: Flow_0pb7kh6
6 ServiceTask ChooseFortune "Choose Fortune": completed { "choose_fortune": "A foolish man listens to his heart. A wise man listens to cookies." } * in: Flow_0pb7kh6 * out: Flow_1iuc1xe
7 ParallelGateway Join: completed * in: Flow_1652shv, Flow_1iuc1xe * out: Flow_0ws7a4m
8 ScriptTask GenerateMessage "Generate Message": waiting * in: Flow_0ws7a4m
```

This time we'll `run` the script task manually.

```ruby
step = execution.child_by_step_id("GenerateMessage")
step.run
```

Now the process is complete.

```ruby
HelloWorld "Hello World" completed *

{
  "name": "Eric",
  "language": "it",
  "formal": false,
  "cookie": true,
  "choose_greeting": "Ciao",
  "choose_fortune": "A foolish man listens to his heart. A wise man listens to cookies.",
  "message": "👋 Ciao Eric 🥠 A foolish man listens to his heart. A wise man listens to cookies."
}

0 StartEvent Start: completed * out: Flow_080794y
1 UserTask IntroduceYourself "Introduce Yourself": completed { "name": "Eric", "language": "it", "formal": false, "cookie": true } * in: Flow_080794y * out: Flow_0t9jhga
2 BoundaryEvent EggTimer "After 2 hours - Times Up!": terminated
3 ParallelGateway Split: completed * in: Flow_0t9jhga * out: Flow_0gi9kt6, Flow_0q1vtg3
4 BusinessRuleTask ChooseGreeting "Choose Greeting": completed { "choose_greeting": "Ciao" } * in: Flow_0gi9kt6 * out: Flow_1652shv
5 ExclusiveGateway WantsCookie "User wants cookie?": completed * in: Flow_0q1vtg3 * out: Flow_0pb7kh6
6 ServiceTask ChooseFortune "Choose Fortune": completed { "choose_fortune": "A foolish man listens to his heart. A wise man listens to cookies." } * in: Flow_0pb7kh6 * out: Flow_1iuc1xe
7 ParallelGateway Join: completed * in: Flow_1652shv, Flow_1iuc1xe * out: Flow_0ws7a4m
8 ScriptTask GenerateMessage "Generate Message": completed { "message": "👋 A foolish man listens to his heart. A wise man listens to cookies." } * in: Flow_0ws7a4m * out: Flow_0gkfhvr
9 EndEvent End: completed * in: Flow_0gkfhvr
```

### Models that won't run

Loading a model (`BPMN.new`) raises `BPMN::InvalidDefinitions`, naming the
element, when it can't run as written: a flow, default flow, boundary host
or message that refers to nothing; a condition that isn't FEEL (`=...`), as
a Camunda 7 `${...}`; or, in an executable process, an element the engine
doesn't run (a complex gateway, a transaction, a standard loop, a cancel
event), or a link with no catch event of its name in its scope. A process that isn't executable loads whatever it holds.
Flows are wired from their `sourceRef` and `targetRef`.

`BPMN.lint(sources)` lists what loads but won't run as meant: Camunda 7
extensions, a service task with no type, a script task with no
`zeebe:script`, a called process or decision that isn't among the sources,
a process that isn't executable.

```ruby
BPMN.lint([bpmn_xml, dmn_xml])
# => ["ServiceTask Charge has no zeebe:taskDefinition type: no service can run it, so it waits for a signal."]
```

As in Zeebe, a gateway none of whose flows can be taken (no condition true,
no default) raises an incident and waits: `execution.incidents`. Signal it,
with variables that change the answer, to go on.

## Documentation

- [Upgrading from 1.x](../UPGRADING.md)
- [Execution](/docs/execution.md): starting, signalling, incidents, saving and restoring, timers, time, the listener, threads
- [Processes](/docs/processes.md)
- [Tasks](/docs/tasks.md)
- [Events](/docs/events.md)
- [Event Definitions](/docs/event_definitions.md)
- [Gateways](/docs/gateways.md)
- [Expressions](/docs/expressions.md)
- [Data Flow](/docs/data_flow.md)

## Installation

Execute:

```bash
$ bundle add bpmn
```

Or install it directly:

```bash
$ gem install bpmn
```

## Development

```bash
$ git clone ...
$ bin/setup
$ cd bpmn
$ bin/rake
$ bin/guard
```

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

Developed by [Connected Bits](http://www.connectedbits.com)
