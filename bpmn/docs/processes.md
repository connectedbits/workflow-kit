# Processes

## Process

A process is the work someone (or something) does to accomplish an objective. A process represents a sequence of steps in the form of a graph.

## SubProcess (WIP)

A SubProcess (Embedded, Event, or AdHoc) has parts that are modeled in a child-level process, a process with its own step flows and start and end states. 

### Event SubProcess

A subprocess with `triggeredByEvent="true"` isn't reached by a flow: its
start event is armed while the process or subprocess around it is active,
and the event starts it. The start event can be a message, timer, signal,
error, escalation or condition.

- Interrupting (the default): the rest of the scope around it is ended, and
  the scope completes when the event subprocess does.
- Non-interrupting (`isInterrupting="false"` on the start event): it runs
  alongside the rest of the scope, which waits for it, and it stays armed,
  so it can run again. A timer fires once.
- An error or escalation thrown inside the scope reaches an event
  subprocess in that scope before a boundary event on the scope.

## CallActivity

A CallActivity is a reusable activity. It's behavior is like a sub process except the sub process is not embedded in the parent, instead it's defined as it's own process and can be reused in other process models.

The `called_element` property can be a string representing the id of the called process or an expression that evaluates to the id.

As in Zeebe, the called process has to be among the sources, and executable: Zeebe doesn't deploy one with `isExecutable="false"`, and loading doesn't check it. A call to one that isn't there, or isn't executable, raises an incident on the call activity.

[source](../lib/bpmn/process.rb) | [tests](../test/bpmn/process_test.rb)