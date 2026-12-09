# Execution

## One context per instance

A context (`BPMN.new(sources)`) holds the models, and the executions it
starts or restores. The way to use it is the way a Rails app uses a state
machine: each process instance's state lives in your database, a row per
instance. When something happens to an instance, you build a context, restore
that one execution, act on it, and save its state again:

```ruby
order.with_lock do # one writer at a time: see "Threads and locking"
  execution = BPMN.restore(sources, execution_state: order.process_state, services:)
  execution.child_by_step_id("ApprovePayment").signal(approved: true)
  execution.run_automated_tasks
  order.update!(process_state: execution.serialize)
end
```

Instances are separate worlds, as in Zeebe: one never sees another's
variables. They act on each other only through your code, a service in one
throwing a message at another, say. Finding which instance a message is
for (by order id, or ticket id) is your database's query.

A context can hold many instances at once, and deliver a message to the one
whose correlation key matches (see [Several instances in one
context](#several-instances-in-one-context)), but that isn't its intended use.

## Starting

```ruby
context = BPMN.new(sources, services:, time_zone: "Europe/Berlin")

execution = context.start                                  # the only executable process, at its plain start event
execution = context.start(process_id: "Order", variables: { order_id: 7 })
execution = context.start(process_id: "Order", start_event_id: "Reopened")

context.start_with_message(message_name: "Order Placed", variables: {}) # => the executions started
context.start_with_signal(signal_name: "Recall")
context.start_with_conditions(variables: { stock: 0 })    # conditional start events that are true
```

The sources are BPMN and DMN XML, in any order. Loading checks what can be
checked: see [Models that won't run](../README.md#models-that-wont-run).
`BPMN.lint(sources)` warns of what loads but won't run as meant.

## Moving an instance on

An execution is a tree: the process at the root, a child for each step it
has reached, and children of those for subprocesses. Steps that wait are
where your code comes in.

```ruby
execution.waiting_tasks                 # tasks waiting, at any depth
execution.waiting_automated_tasks       # those the engine can run
execution.waiting_steps                 # every step waiting: tasks, events, boundary events
execution.subscriptions                 # what those wait for: messages, signals, timers, conditions
execution.child_by_step_id("Approve")   # the step's execution, by the model's id
execution.children_by_step_id("Nag")    # all of them, for a step reached more than once
execution.print                         # the tree, to $stdout or to an IO you pass
```

Each of `subscriptions` has a `type` (`:message`, `:signal`, `:timer` or
`:condition`), the `name` of the message or signal (or the condition's
expression), the message's `correlation_key`, the timer's `due_at`, and
the waiting step's `execution`: what Operate shows as an instance's
subscriptions and timers.

- `signal(variables)` completes a waiting step: a user task when its form is
  submitted, a service task whose job ran outside the engine. The variables
  are merged into the process's (a step's result variable or output mappings
  can say where they go: see [Data Flow](data_flow.md)).
- `run` runs an automated step: a script, a decision, a service task with a
  service registered for its type. `run_automated_tasks` runs each one
  waiting, once. A step it reaches on the way waits for the next call, so to
  run until nothing more can run:

  ```ruby
  loop do
    runnable = execution.waiting_automated_tasks.reject(&:incident?)
    execution.run_automated_tasks
    break if execution.waiting_automated_tasks.reject(&:incident?) == runnable
  end
  ```

  A service task with no service registered stays waiting through this: as
  in Zeebe, it's a job for a worker outside the engine, which signals it.
- `terminate` ends a step, or the whole instance, where it is.

```ruby
execution.status       # "started", "waiting", "completed" or "terminated"
execution.completed?   # and waiting?, terminated?, ended?
execution.variables    # the process's; a step's own are on its execution
```

A process, or a subprocess, is `"started"` while its steps run, from when
it starts until it ends: an instance waiting on a user task is `"started"`,
and the task's own execution is `"waiting"`. A step that waits (a task, a
catching event, a gateway with an incident) is `"waiting"`; one that
passes straight through is seen only once it's `"completed"`. A step is
`"activated"` only for the moment before it starts. `started?` says it
has a `started_at`, and stays true once it has ended; to ask whether a
process is still running, ask `!ended?`.

### Values from a web form

This is about your app's own web form, an HTML form posted to a Rails
controller, say. A Zeebe (Camunda) form is something else: the form a user
task names in the model (`form_key`, or `form_id` on its form definition),
a JSON schema that the engine doesn't render or read. Rendered with
Camunda's form-js, a Zeebe form usually submits JSON with its values
already typed (a checkbox as `true`), which can go to `signal` as it is.

A web form submits only text. The engine takes values as they are: it
doesn't guess that the text `"true"` is a boolean, or `"19.99"` a number.
FEEL compares by type, so `approved = true` is null for `"true"`, and a
gateway that tests it takes no flow. Convert values to the types the model
expects before signalling. Rails' own types do it as Rails would for a
model's attributes:

```ruby
form = params.require(:review).permit(:approved, :amount, :due_on)
execution.child_by_step_id("Review").signal(
  approved: ActiveModel::Type::Boolean.new.cast(form[:approved]), # "1", "true", "on" => true
  amount:   ActiveModel::Type::Decimal.new.cast(form[:amount]),   # "19.99" => BigDecimal
  due_on:   ActiveModel::Type::Date.new.cast(form[:due_on]),      # "2026-12-24" => Date
)
```

For many fields, a form object with `ActiveModel::Attributes`
(`attribute :approved, :boolean`) does the same, and its `attributes`
are the variables. Permitted `ActionController::Parameters` are taken as
their hash; unpermitted ones raise `ActionController::UnfilteredParameters`,
as strong parameters mean them to.

## Messages, signals and errors

From outside, an instance is told things by name:

```ruby
execution.throw_message("Order Paid", correlation_key: order.id, variables: { amount: 30 })
execution.throw_signal("Recall")
execution.child_by_step_id("Charge").throw_error("card-declined", message: "Insufficient funds") # by errorCode, as a Zeebe worker throws it
```

A message thrown before anything waits for it is lost, unless it is given a
time to live: see [Message Event
Definition](event_definitions.md#message-event-definition). With
`context.throw_message` and `ttl:`, the message is buffered in the context
and goes to a catcher that starts waiting later; buffered messages are part
of the context's state (below).

## Incidents

As in Zeebe, a step that can't go on raises an incident and waits, rather
than raising an exception at your code:

- a service that raises, once its retries run out, and a script or decision
  that raises;
- an error that nothing catches;
- a gateway with no flow it can take;
- a decision, or a called process, that no source has;
- a multi-instance activity whose collection is null, or not a list;
- a correlation key, or a timer's value, that comes out null or isn't a time;
- a user task's assignee, candidates or dates that fail to evaluate, or
  come out of the wrong type.

```ruby
execution.incidents                     # the executions with one, at any depth
execution.incidents.first.incident      # => { "message" => "ServiceTask Charge: IOError: ...", ... }
execution.incidents.each(&:resolve_incident) # clear it, and try again what raised it
step.signal(variables)                  # or complete the step with what it needed
```

Resolving tries again what raised the incident, which raises it again if
it still fails, so fix the cause first (a variable, say, set on the step's
execution or the process's):

- an automated step runs again;
- a user task evaluates its assignee, candidates and dates again;
- an error nothing caught is thrown again;
- a gateway evaluates its conditions again;
- a call activity looks for its process again;
- a catching event evaluates its correlation key or timer again.

`run_automated_tasks` passes over a step with an incident, so a broken
service isn't called again on every pass. The listener gets
`:incident_raised` and `:incident_resolved`.

## Saving and restoring

```ruby
state = execution.serialize    # JSON text
execution = BPMN.restore(sources, execution_state: state, services:, time_zone:)
```

The state is the instance's alone: its tree, its variables (with their
types: see [Usage](../README.md#usage)), its timers. Give the services and
time zone again, or set them in `BPMN.config`; `BPMN.restore` reads a
state as text or parsed, and leaves the one it's given as it was.

A saved state names the version of its format (`"version"`). A state
saved by an older version of the engine is upgraded as it is read, and
one saved by a newer one is refused. An instance started under older
rules keeps them, so that the model it was started with still runs as
written. A state saved by 1.x or 0.5.0, which has no version, keeps
their shape for a decision with one output, a hash of it by name
(`{"greeting" => "Ciao"}`). Its variables come back as they were
saved, untyped: a date that was saved as text is text.

Don't change the state you save; read it with `BPMN.restore`.

A step is found again by its id in the model, so a model changed under a
saved instance must keep the ids of the steps instances wait at. One whose
step is gone raises when restored.

The context keeps a little state of its own, besides its executions': the
buffered messages, and when each timer start event fires next. An app that
uses either keeps it too, beside the instances':

```ruby
context_state = context.serialize_state
context = BPMN.new(sources).restore_state(context_state)
```

## Timers

The engine has no clock of its own. Your scheduler asks when the next timer
is due and calls in then:

```ruby
execution.next_timer_expires_at # => a Time, or nil
execution.check_expired_timers  # fires those due
```

For a cron job that wakes every minute, store `next_timer_expires_at` on the
row and look for the rows due. See [Timers and the
scheduler](event_definitions.md#timers-and-the-scheduler) for timer start
events, and the context-wide calls.

## Time

The engine reads the time as `Time.current` (with ActiveSupport) or
`Time.now`, so ActiveSupport's `travel_to`, or Timecop, sets it in tests.
To give it a clock of your own, as for a simulation or an app without
ActiveSupport, set `FEEL.config.clock`, which FEEL's `now()` reads too:

```ruby
FEEL.config.clock = -> { simulation.time } # a Time
```

It's global, for every thread. A test that sets it puts it back when it's
done, or the tests after it keep the time it set:

```ruby
after { FEEL.config.clock = nil } # the system clock again
```

Dates and times without a zone, cron expressions, and the days a duration
adds are in the context's time zone: `BPMN.new(sources, time_zone:)`, or
`BPMN.config.time_zone` for every context, UTC unless set. A Rails app
will usually want its own:

```ruby
BPMN.configure { |config| config.time_zone = Rails.application.config.time_zone }
```

## The listener

One listener, for every context, hears what happens:

```ruby
BPMN.configure do |config|
  config.listener = lambda do |(event, details)|
    Rails.logger.info("bpmn #{event} #{details[:execution]&.step&.id}")
  end
end
```

It's called with one argument, an Array of the event and a Hash of details.
`details[:execution]` is the execution it happened at, unless noted.

| Event | Details | When |
|---|---|---|
| `:execution_started` | | a process or step starts |
| `:execution_waited` | | a step waits (each time `run` leaves it waiting, too) |
| `:execution_ended` | | a step or process completes or is terminated |
| `:flow_taken` | `sequence_flow` | a sequence flow is taken |
| `:message_thrown` | `message_name`, `correlation_key`, `executions` (the instances reached) | a message is thrown; `execution` too when thrown at one |
| `:message_rejected` | `message_name`, `correlation_key`, `message_id`; no `execution` | a message's `message_id` is already buffered |
| `:signal_thrown` | `signal_name` | a signal is thrown |
| `:error_thrown` | `error_name` (the code thrown) | an error is thrown |
| `:escalation_thrown` | `escalation_name` | an escalation is thrown |
| `:compensation_thrown` | `activity_ids` | compensation starts |
| `:incident_raised` | `incident` | an incident is raised |
| `:incident_resolved` | | `resolve_incident` clears one |
| `:condition_failed` | `error`; `start_event` instead of `execution` for a conditional start | a condition raised, and counts as false |

The listener runs inside the engine's call, holding the context's lock (see
below): keep it quick, and don't wait in it for another thread that uses the
same context.

## Threads and locking

Every call that changes a context or its executions holds the context's
lock, so threads that share an in-memory context act on it one at a time: a
timer that comes due while a service runs on another thread waits for the
service to finish, and then finds its task done. The lock is reentrant; hold
it to make several calls one step:

```ruby
context.synchronize do
  approve = execution.child_by_step_id("Approve")
  approve.signal(approved: true) if approve&.waiting?
end
```

The lock can't reach across processes. When instances are saved and
restored, a context per call, two calls for the same instance (a web request
and a timer job, say) each restore their own copy, and the second save
overwrites the first. Seeing that one call at a time works on an instance is
your code's job: a row lock (`with_lock`, above), or a job queue that runs
one job per instance at a time.

## Several instances in one context

A context that lives in memory and starts many instances works, for tests,
or a short-lived run of a few processes in one Ruby process:

```ruby
context = BPMN.new(sources, services:)
10.times { |n| context.start(variables: { deploy_id: n }) }
context.throw_message("Approved", correlation_key: 3) # reaches the instance waiting with key 3
context.next_timer_at   # the soonest timer of any instance
context.check_timers    # fires those due, in every instance
```

Mind that:

- Nothing is saved unless you save it: the instances are lost with the
  process.
- The context keeps every execution it started, ended or not.
  `context.forget_ended` lets go of the ended ones.
- `throw_message`, `next_timer_at` and `check_timers` look through every
  instance, so they cost more as instances pile up.

[source](../lib/bpmn/context.rb) | [tests](../test/bpmn/context_test.rb)
