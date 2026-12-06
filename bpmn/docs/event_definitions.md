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

An error thrown by an error end event, or by `execution.throw_error(name)` at
a task, goes to the nearest catcher around the thrower: an error event
subprocess in the scope, then a boundary event on the activity around it,
and so on out, through call activities. A catcher with that error's name
wins over one with no error, which catches any. An interrupting catcher ends
the activity it's on.

As in Zeebe, an error nothing catches raises an incident at the thrower: an
end event with one doesn't end, so the process doesn't complete, and a task
with one stays waiting until it is signaled. The listener gets
`:incident_raised`.

```ruby
execution.incidents # => the executions with an incident, at any depth
execution.incidents.first.incident # => { "message" => "...", "error_name" => "Failed" }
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
context.throw_message("Order Paid", correlation_key: order.id, ttl: 1.hour) # or "PT1H", or seconds
context.throw_message("Order Paid", correlation_key: order.id, ttl: 1.hour, message_id: "payment-123")
```

A message with the `message_id` of one still buffered under its name is
rejected: it reaches nothing, and the listener gets `:message_rejected`.

The buffer belongs to the context. A host that keeps processes between calls
keeps it too:

```ruby
state = context.serialize_message_buffer
context.restore_message_buffer(state)
```

## Terminate Event Definition

## Timer Event Definition

Timer events are events which are triggered by a bpmn:TimerEventDefinition. They can be used as start event, intermediate event or boundary events. Boundary events can be interrupting or not. Timers are configured using an ISO 8601 time format.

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

### Time Cycle

An ISO 8601 repeating interval: `R3/PT10M` fires three times, ten minutes
apart; `R/PT1H` fires every hour without end; `R2/2030-01-02T09:00:00Z/P1D`
starts at a given time. A non-interrupting boundary event or event
subprocess fires on each repetition while its scope is active; any other
timer fires once, at the first.

A cycle can also be a cron expression, as Zeebe takes them: Spring's six
fields, seconds first (`0 0 9 * * MON-FRI` is 9:00 each weekday). It repeats
without end, in UTC. Spring's `L`, `W` and `#` forms and the `@daily`-style
macros work; when both day fields are given, a day must match both.

A date, duration or cycle can also be a FEEL expression starting with `=`,
such as `=duration(wait)`.

The engine has no clock of its own: an external scheduler calls in.

Timers in a running process fire when the host calls
`execution.check_expired_timers`; `execution.next_timer_expires_at` says
when to call it next.

### Timer Start Events

A process with a timer start event is started by the scheduler too. The
context says when one next fires, and starts those that fired since the
scheduler last called:

```ruby
context.next_timer_start_at(after: last_call, deployed_at: deployed_at) # => a Time, or nil
context.start_with_timers(after: last_call, now: Time.current, deployed_at: deployed_at) # => the executions started
```

`deployed_at`, when the definitions were deployed, is what a duration and a
cycle without a start count from, as in Zeebe; it's needed only for those. A
timer that fired more than once since `after` starts one process, so a
scheduler that was down doesn't start a backlog. Expressions in a timer start
event see no variables.

[source](../lib/bpmn/event_definition.rb) | [tests](../test/bpmn/event_definition_test.rb)