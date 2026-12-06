# Event Definitions

Event definitions futher describe the behavior of an event.

## Error Event Definition

## Message Event Definition

A message is delivered to one waiting catcher per process: an intermediate catch
event or boundary event waiting for a message with that name.

```ruby
# Every process started or restored in this context; returns those reached.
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

[source](../lib/bpmn/event_definition.rb) | [tests](../test/bpmn/event_definition_test.rb)