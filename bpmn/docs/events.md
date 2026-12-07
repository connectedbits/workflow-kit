# Events

An event is something important that happens during a business process. Events are classified by their:

* Trigger: why the event is fired (ie: reception of message, time condition, etc.)
* Behavior: throwing/catching, interrupting/non-interrupting
* Type: start, end, intermediate, boundary

This engine supports the following event types:

## Start Event

Represents the start of a process or subprocess. A plain start event is
where `context.start` begins; a message, signal, timer or conditional one
starts the process when that happens (`start_with_message`,
`start_with_signal`, `check_timers`, `start_with_conditions`). In an event
subprocess, the start event's trigger starts the subprocess: see
[Processes](processes.md#event-subprocess).

## Intermediate Catch Event

Placed between activities, it waits for its trigger, then goes on: a
message (`throw_message`), a timer (`check_expired_timers`), a signal, or a
condition, checked again each time the variables change. After an
event-based gateway, the first of its events to trigger wins, and the
others are canceled.

## Intermediate Throw Event

Placed between activities, it throws at once and goes on: a message to a
catcher in the same process, a signal to every catcher, an escalation, or
compensation (which waits for the handlers to finish). One with no event
definition just passes through.

## Boundary Event

Attached to an activity, it waits for its trigger while the activity runs:
a timer, message, signal, error, escalation or condition. An interrupting
one (the default) ends the activity and takes its own flow; a
non-interrupting one (`cancelActivity="false"`) takes its flow beside the
activity, which goes on. When the activity ends first, its boundary events
are canceled. A compensation boundary event never waits: see [Compensate
Event Definition](event_definitions.md#compensate-event-definition).

## End Event

Ends its path. The process (or subprocess) completes when every path has
ended. An end event can also throw as it ends: a message, signal, error,
escalation or compensation. A terminate end event ends its whole scope at
once.

The event definitions are described in [Event
Definitions](event_definitions.md).

[source](../lib/bpmn/event.rb) | [tests](../test/bpmn/event_test.rb)
