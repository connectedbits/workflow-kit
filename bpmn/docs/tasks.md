# Tasks

A task has no internal parts, it represents a single unit of work. A task can be run by the engine (`run_automated_tasks`: a script, a business rule, or a service task with a service registered for its type) or completed from outside with `signal` (a task, user task, or a service task with no service registered).

## Task

This is a generic representation of a task. It waits for a signal.

## UserTask

This task represents work done by a human user: it waits for a signal, with
what the user submitted. The form it names is on the step, one of three ways
as in Zeebe: `form_key`; `form_id`, a linked Camunda form, with
`form_binding_type` and `form_version_tag`; or `external_reference`, such
as a URL.

Its assignee, candidate groups and users, due and follow-up dates, and
priority are evaluated when the task activates, as Zeebe does, and kept on its
execution for your app to show:

```ruby
task = execution.waiting_tasks.first
task.assignee          # => "ann"                  assignee="=owner"
task.candidate_groups  # => ["ops", "leads"]       candidateGroups="ops, leads", or a list from "="
task.candidate_users   # => ["bo"]
task.due_date          # => 2026-12-24 09:00:00 UTC  dueDate="2026-12-24T09:00:00Z", or "=now() + duration(...)"
task.follow_up_date    # => nil                    none given, or it came out null
task.priority          # => 50                     Zeebe's default; priority="80", or "=..."
```

A static value is used as written; candidates are a comma-separated list,
dates ISO 8601 date-times with an offset, and a priority (a Camunda user
task's `zeebe:priorityDefinition`) a whole number from 0 to 100. One that
fails to evaluate, or isn't text, a list of text, a date and time with an
offset, or a priority, raises
an incident on the task; resolving it evaluates them again. The step
itself (`task.step.assignee`, ...) gives the model's text.

## Service Task

This task represents work done by a service: one registered for its task type
(`BPMN.config.services`, or `BPMN.new(sources, services:)`), called with the
task's variables and headers. With none registered it waits for a worker
outside the engine to signal it. A service that raises is retried up to the
task's `retries`, then raises an incident; one that raises
`BPMN::ServiceError` throws a BPMN error instead. See the README's "Service
tasks".

## Script Task

The engine evaluates its `zeebe:script` FEEL expression and stores the value
in its `resultVariable`, null included:

```xml
<bpmn:scriptTask id="Total">
  <bpmn:extensionElements>
    <zeebe:script expression="=sum(items.price)" resultVariable="total" />
  </bpmn:extensionElements>
</bpmn:scriptTask>
```

A script that raises gets an incident.

## Business Rule Task

The engine evaluates the DMN decision its `zeebe:calledDecision` names
(the decision id can be an expression), from a DMN source given with the
BPMN, and stores the decision's value in its `resultVariable`: a single
output's value, or a context of several outputs, as in Zeebe.

```xml
<bpmn:businessRuleTask id="Rate">
  <bpmn:extensionElements>
    <zeebe:calledDecision decisionId="shipping_rate" resultVariable="rate" />
  </bpmn:extensionElements>
</bpmn:businessRuleTask>
```

A decision that no source has raises an incident. With a
`zeebe:taskDefinition` instead, the task is a job, done by a service like a
service task.

## Receive Task

A receive task waits for its message, as a message catch event does: the
message's correlation key is evaluated when the task is entered, and
`throw_message` with that name and key (on the execution or the context)
completes it, with the message's variables. Boundary events attach to it.

```xml
<bpmn:receiveTask id="Paid" messageRef="Message_Paid" />
```

## Send Task

As in Zeebe, a send task is a job worker, run like a service task by its
`zeebe:taskDefinition` type.

## Manual Task

A manual task is done outside the engine, so it completes as soon as it's
reached, as in Zeebe.

## Multi-Instance Activities

Any task, subprocess or call activity can run once per item of a list, as in
Zeebe:

```xml
<bpmn:userTask id="Review">
  <bpmn:multiInstanceLoopCharacteristics isSequential="false">
    <bpmn:extensionElements>
      <zeebe:loopCharacteristics inputCollection="=reviewers" inputElement="reviewer"
                                 outputCollection="decisions" outputElement="=decision" />
    </bpmn:extensionElements>
    <bpmn:completionCondition>=numberOfCompletedInstances &gt;= 2</bpmn:completionCondition>
  </bpmn:multiInstanceLoopCharacteristics>
</bpmn:userTask>
```

- The activity's execution (the body) has one child per item, an instance.
  Each has the item under `inputElement` and its 1-based `loopCounter`,
  both local to it. Its input and output mappings apply per instance.
  `execution.waiting_tasks` lists the waiting instances.
- In parallel, every instance starts at once; in sequence
  (`isSequential="true"`), each starts when the one before completes.
- As each instance completes, `outputElement` is evaluated in its scope
  and stored at its position in `outputCollection`, so the list is in the
  items' order; instances that didn't complete leave `nil`.
- The completion condition is checked after each instance, with
  `numberOfInstances`, `numberOfActiveInstances`,
  `numberOfCompletedInstances` and `numberOfTerminatedInstances` in scope.
  Once it is true, the other instances are terminated and the activity
  completes.
- An empty collection completes the activity at once. One that is null, or
  not a list, raises an incident, as in Zeebe: `resolve_incident`, or a
  signal with variables that make it a list, starts the instances.
- Boundary events attach to the body: an interrupting one ends every
  instance.

[source](../lib/bpmn/task.rb) | [tests](../test/bpmn/task_test.rb)
