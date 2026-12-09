# Event Definitions

Event definitions futher describe the behavior of an event.

## Compensate Event Definition

Compensation undoes work already done, as in Zeebe. An activity's
compensation boundary event is linked by an association to its handler, an
activity marked `isForCompensation="true"` that no flow reaches:

```xml
<bpmn:userTask id="BookHotel" />
<bpmn:boundaryEvent id="BookHotelCompensation" attachedToRef="BookHotel">
  <bpmn:compensateEventDefinition />
</bpmn:boundaryEvent>
<bpmn:userTask id="CancelHotel" isForCompensation="true" />
<bpmn:association sourceRef="BookHotelCompensation" targetRef="CancelHotel" />
```

The boundary event never waits while its activity runs. As in Zeebe:

- A compensation intermediate throw event or end event starts the handler of
  each activity completed in its scope, all at once and in no promised order,
  and waits until they have all ended before going on. To set an order, throw
  one event per activity, each with an `activityRef`.
- An activity completed twice is compensated twice. Active and terminated
  activities aren't compensated.
- A completed subprocess stands for the activities inside it, at any depth.
  Compensation stops at a call activity.
- A multi-instance activity is compensated once, and only if all its
  instances completed; mark the handler multi-instance to run it per item.
- Thrown in an event subprocess, compensation reaches the scope around it.

An activity is compensated once, however many events throw compensation. The
handlers run in the scope compensation was thrown for, so they see its
variables, with their input mappings applied. The listener gets
`:compensation_thrown` with the activities.

## Error Event Definition

An error thrown by an error end event, by `execution.throw_error(code)` at
a task, or by a service that raises `BPMN::ServiceError`, goes to the nearest catcher around the thrower: an error event
subprocess in the scope, then a boundary event on the activity around it,
and so on out, through call activities. As in Zeebe, an error goes by its
`errorCode` (an end event throws its error's code, or its name when it has
none), and a catcher takes its error's code or name. A catcher with that
error wins over one with no error, which catches any. Escalations go by
`escalationCode` the same way. An interrupting catcher ends
the activity it's on.

As in Zeebe, an error nothing catches raises an incident at the thrower,
with the message given to `throw_error(code, message:)` or `ServiceError`: an
end event with one doesn't end, so the process doesn't complete, and a task
with one stays waiting until it is signaled. The listener gets
`:incident_raised`.

```ruby
execution.incidents # => the executions with an incident, at any depth
execution.incidents.first.incident # => { "message" => "...", "error_name" => "failed" } (the code thrown)
```

## Link Event Definition

A link joins two parts of one scope (a process or a subprocess) without
a flow between them, as in Zeebe: a link throw event goes on at the link
catch event with the same name, which doesn't wait. A link goes only
within its scope. Loading checks what Zeebe checks when it deploys a
model: every link throw event has a catch event of its name in its scope,
and no two catch events in a scope share a name.

```xml
<bpmn:intermediateThrowEvent id="Retry"><bpmn:linkEventDefinition name="review" /></bpmn:intermediateThrowEvent>
<bpmn:intermediateCatchEvent id="Again"><bpmn:linkEventDefinition name="review" /></bpmn:intermediateCatchEvent>
```

## Message Event Definition

A message is delivered to one waiting catcher: an intermediate catch event,
boundary event or receive task waiting for a message with that name. As in
Zeebe, it reaches at most one instance of each process.

```ruby
# The processes started or restored in this context; returns those reached.
context.throw_message("Order Paid", correlation_key: order.id, variables: { amount: 30 })

# One process.
execution.throw_message("Order Paid", correlation_key: order.id)

# Processes with a message start event.
context.start_with_message(message_name: "Order Placed")
```

As in Zeebe, a message can name a correlation key, evaluated when a catcher
starts waiting. A message then reaches only catchers waiting with the same key,
compared as text; a message without a key reaches only catchers without one.

```xml
<bpmn:message id="Message_Paid" name="Order Paid">
  <bpmn:extensionElements>
    <zeebe:subscription correlationKey="=order_id" />
  </bpmn:extensionElements>
</bpmn:message>
```

A message throw event sends its message, with its key evaluated where it is
thrown, to a catcher in the same process.

### Buffered Messages

A message published with a time to live is kept until it expires, as in
Zeebe: a catcher that starts waiting later, with the same name and key, gets
it, once each process has settled. It still reaches at most one instance of
each process, counting the ones it reached when published.

```ruby
context.throw_message("Order Paid", correlation_key: order.id, ttl: "PT1H") # or seconds, or 1.hour with ActiveSupport
context.throw_message("Order Paid", correlation_key: order.id, ttl: "PT1H", message_id: "payment-123")
```

A message with the `message_id` of one still buffered under its name is
rejected: it reaches nothing, and the listener gets `:message_rejected`.

The buffer belongs to the context, and is part of its state (see
[Timers and the scheduler](#timers-and-the-scheduler)).

## Terminate Event Definition

A terminate end event ends its scope at once, as in Zeebe: everything else
active in it is terminated, and the scope completes. In a subprocess, the
process goes on past the subprocess.

## Timer Event Definition

A timer can start a process, wait between activities, or wait on an activity as a boundary event. It is a date, a duration or a cycle, in ISO 8601 or as a FEEL expression. Static text the engine can't read is refused when an executable model loads; an expression whose value isn't a time raises an incident.

### Time Duration

Specify how long the timer should run before it's fired. These are specified as ISO 8601 durations.

Example (timer will expire in 4 days):

```xml
<bpmn:timerEventDefinition>
  <bpmn:timeDuration>P4D</bpmn:timeDuration>
</bpmn:timerEventDefinition>
```

### Time Date

When the timer fires, as an ISO 8601 date and time: `2030-01-02T09:00:00Z`.
As in Zeebe, a zone id can follow the offset,
`2030-01-02T10:00:00+01:00[Europe/Berlin]`; a time with neither is in the
context's time zone (see below).

### Time Cycle

An ISO 8601 repeating interval: `R3/PT10M` fires three times, ten minutes
apart; `R/PT1H` fires every hour without end; `R2/2030-01-02T09:00:00Z/P1D`
starts at a given time. A non-interrupting boundary event or event
subprocess fires on each repetition while its scope is active; any other
timer fires once, at the first.

A cycle's start can carry a zone id too; days and months added to it keep
that zone's wall clock, through summer time.

A cycle can also be a cron expression, as Zeebe takes them: Spring's six
fields, seconds first (`0 0 9 * * MON-FRI` is 9:00 each weekday). It repeats
without end. Spring's `L`, `W` and `#` forms and the `@daily`-style macros
work; when both day fields are given, a day must match both.

A cron expression runs on the wall clock of the context's time zone, UTC
unless set, or of one it names first with `CRON_TZ=` (or `TZ=`), an
extension Zeebe doesn't read:

```ruby
BPMN.configure { |config| config.time_zone = "Europe/Berlin" } # every context
BPMN.new(sources, time_zone: "America/New_York")                # this one
```

```xml
<bpmn:timeCycle>CRON_TZ=Asia/Tokyo 0 0 9 * * MON-FRI</bpmn:timeCycle>
```

A time that the change to summer time skips is skipped; in the hour the
change back repeats, it fires the first time only.

A timer that fires late fires once, however many times it was due, then
goes on from then: a cycle an interval after it fired (or after it was due,
if that's still ahead), a cron expression at its next time. Camunda's docs
say as much of a cycle whose start has passed.

A date, duration or cycle can also be a FEEL expression starting with `=`,
such as `=duration(wait)`.

### Timers and the scheduler

The engine has no clock of its own: an external scheduler calls in. The
context says when it next has a timer to fire, and fires those that are
due: it starts the processes whose timer start events are, and fires the
timers that the processes it started or restored wait on.

```ruby
context.next_timer_at  # => a Time, or nil: call check_timers then
context.check_timers   # => the executions it started
```

For timer start events alone, `context.next_timer_start_at` and
`context.start_with_timers`; for one process, `execution.next_timer_expires_at`
and `execution.check_expired_timers`.

The context schedules a timer start event when it first sees it, as Zeebe
does on deployment: a date fires then (at once if it has passed), a
duration that long after, a cycle at its start or an interval after. A
changed timer is scheduled anew, and the schedule drops those no longer in
the definitions. Expressions in a timer start event see no variables.

The schedule, like the buffered messages, is the context's state, which a
host that builds a context per call keeps beside its executions':

```ruby
state = context.serialize_state
context = BPMN.new(sources).restore_state(state)
```

[source](../lib/bpmn/event_definition.rb) | [tests](../test/bpmn/event_definition_test.rb)